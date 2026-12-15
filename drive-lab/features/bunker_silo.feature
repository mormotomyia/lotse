Feature: The full unloader tips into a bunker silo (lesson 6, decided by the user 2026-12-15)
  The chaff goes into a bunker silo (Fahrsilo), not only to an unloading trigger. The user compacts and pushes it himself
  with a wheel loader or a roller, his way unknown to the Lotse; the Lotse only tips properly: it drives forwards into the
  silo and unloads while it drives, so the load spreads over the length, then it drives out again.
  The way by road is the same as to an unloading trigger (silo_by_road.feature): it ends at the silo's marker. What the
  game's silo is and how the game tips: drive-lab/notes/bunker-silo.md.

  Background:
    Given one chopper and its unloaders, each a Fendt 1050 with a Cargos 750 (44,500 litres, empty in 14 s while tipping)
    And a bunker silo of the game: its inner area by three corners, its open ends
    And the silo's marker of the network before an open end of it

  Scenario: The silo as the game has it  [TestBunker.testTheSiloFromTheGamesArea, TestBunker.testTheMarkerLiesBeforeAnOpenEnd]
    Given the three corners of its inner area (start, across, along) and which ends are open
    Then the Lotse knows its length, its width inside its walls and where each open end is
    And a marker inside the silo, or not before an open end, it says so before anybody sets off

  Scenario: Lanes across the width  [TestBunker.testLanesAcrossTheWidth]
    Then the rig keeps 0.5 m to each wall
    And there are as many lanes as the wagon's discharge line (2.5 m wide on the Cargos) needs to cover the width less the two 0.5 m
    And in a silo with room for one only it drives in the middle

  Scenario: The heap grows evenly  [TestBunker.testEveryPlaceOnceARound, TestBunker.testTheFarthestInFirst, TestBunker.testOnlyAsFarAsTheWagonReaches]
    Given the places to tip: each lane cut along into pieces no longer than one load covers at the tipping speed
    Then every place gets one load in a round before any place gets a second one
    And in a round the piece farthest in comes first, the lanes taken in turn from one side to the other
    And with one open end a piece reaches only as far in as the wagon's rear gets, driving forwards to the back wall

  Scenario: As fast as spreads the load  [TestBunker.testTheSpeedSpreadsTheLoad, TestBunkerSilo.testTheLoadSpreadsOverItsPiece]
    Then it drives so fast that the wagon is empty at the end of its piece, at most 8 km/h
    And it tips only while its rear is over its piece and it drives at least half that speed
    And when it has to stop it stops tipping, and tips again when it drives on
    And what is left at the end of its piece it tips on along its lane, standing at the end of the lane if need be

  Scenario: One open end: in forwards, straight back out  [TestBunker.testOneOpenEndStraightBackOut, TestBunkerSilo.testOneOpenEnd]
    Given a silo with a back wall
    Then the rig comes onto its lane before the silo and drives in straight
    And it backs out straight along the same lane until the front of the tractor is clear of the silo
    And from there it finds its way onto the road beyond the marker, clear of the one that waits there
    And it never touches a wall

  Scenario: Two open ends: drive through  [TestBunker.testTwoOpenEndsDriveThrough, TestBunkerSilo.testDriveThrough]
    Given a silo open at both ends
    Then the rig drives straight through it and out of the other end, and on to the road beyond it

  Scenario: The compactor is in the silo, its way unknown  [TestTraffic.testAVehicleWhoseWayNobodyKnows, TestBunkerSilo.testRuleAToTheCompactor]
    Given the user's compactor drives about in the silo
    Then the Lotse sees only where it is: its body is an obstacle that moves
    And rule A holds to it along the unloader's own way, front to rear, forwards and backwards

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
    Then the ways into and out of the silo, one for each lane, are worked out once, a little each frame
    And in the game's Lua that works without coroutines

  Scenario: Lesson 6: a full one by road into the silo and back  [TestChallenges]
    Given the field by the road of the user's network and a silo open at both ends at the marker "Silage-2"
    And the user's compactor drives to and fro in it
    Then the full one comes by road, tips through the silo, leaves it and comes back by road
