Feature: The full unloader drives to the silo by road and comes back (lesson 5: driving together, with lesson 4: the road)
  A field lies beside a road of the user's AutoDrive network. A full unloader leaves the field by its gate, joins the road,
  unloads at a marker of the network and comes back by road to its crew.
  Inside the field its crew decides where it goes, as ever (silo_trips.feature); on the road the right of way of the network
  holds (right_of_way.feature). The border is the straight piece of track outside the gate.
  The made-up yard 80 m beyond the gate (silo_trips.feature) stays for fields without a road.

  Scenario: Where the field and the road meet  [TestFieldAccess.testAGateAndATrackToTheRoad, TestFieldAccess.testTheGateTheUserHas, TestFieldAccess.testNoRoadNoWay]
    Given a field and a network with a road beside it
    Then the gate is where the track to the road and the way to the silo and back are short, or where the user has it
    And the track leads out onto the lane that goes to the silo, and in from the lane one comes back on
    And where there is no road near, or no way to the silo, it says so

  Scenario: No way to the silo forwards  [TestTrips.testASiloNobodyGetsTo]
    Given a marker nobody gets to by AutoDrive's rules
    Then it says so before anybody sets off

  Scenario: A track the rig can drive  [TestFieldAccess.testTheRigCanDriveTheTrack, TestFieldAccess.testItsFrontStaysOnItsLane]
    Then no bend of the track is tighter than the rig can drive with its wagon
    And it comes onto its lane so gently that its front does not swing out into the one beside it (3.3 m off on the map's roads)

  Scenario: Room to wait off the road  [TestFieldAccess.testRoomToWaitOffTheRoad, TestRoundByRoad.testBackFromWhereItWaits, TestSiloByRoad.testItWaitsBeforeTheGate]
    Given an empty one comes back and its crew has no place for it yet
    Then it stands on the track with all of it off the road, and the full one gets out past it

  Scenario: The road goes before the track  [TestFieldAccess.testTheRoadGoesBeforeTheTrack]
    Given the track is part of the network, as one recorded by hand
    Then where it meets the road whoever is on the road goes first

  Scenario: The full one drives to the silo and comes back empty  [TestSiloByRoad.testThereAndBack]
    Given one chopper and two unloaders on a field of 120 m by 130 m beside a road, the silo 360 m off by road
    When a wagon is full
    Then it drives out of the gate, by road to the marker of the silo, and unloads there
    And it comes back by road, joins its crew and takes over again when the other one is full
    And all of the maize lands in the wagons, nobody touches another, breaks rule A or drives through standing maize

  Scenario: Its crew knows how long the way back takes  [TestSiloByRoad.testItsCrewReckonsWithTheWayByRoad]
    Given the way by road is worked out, each bend with the speed it allows
    Then its crew looks for a place for it as soon as it leaves the silo, and reckons with the way by road and over the field
    And the way by road takes as long as reckoned, to an eighth of it, if nobody is in its way

  Scenario: One way from the silo to the crew  [TestSiloByRoad.testItComesInWithoutAStop, TestWayGrows]
    Given the crew has found a place for it while it is on the road
    Then it drives off the road, through the gate and on to its place without a stop in between
    And what was settled at a junction it is at meanwhile stays settled

  Scenario: Field rules inside, junction rules on the road  [TestSiloByRoad.testTheRoadGoesFirst, TestWayGrows.testOnTheRoadTheyAreNoTeam, TestWayGrows.testOnItsWayOntoTheRoadItGetsItsJunctions]
    Given others drive along the road past the gate
    When the full one comes to the road
    Then it waits on the track until the road is free for it
    And two of one crew that meet on the road give way to each other as anyone does

  Scenario: The next one is not back in time  [TestSiloByRoad.testTheNextOneIsNotBackYet]
    Given unloading takes longer than the next wagon lasts
    Then the chopper waits, and none of the maize is lost

  Scenario: Several choppers, one silo  [TestSiloByRoad.testSeveralChoppers, TestSiloByRoad.testTheyRestWhereTheyAreInNobodysWay, TestTrips.testPlacesToRestOffTheRoad]
    Given two choppers and five unloaders
    When an empty one that nobody needs stands at the silo and the next full one comes
    Then it leaves the silo and rests on the way back: on a recorded track, not on the map's roads, clear of the junctions
    And the one nearest the field is called first, as nobody gets past it there

  Scenario: Nothing takes long in one frame  [TestSiloByRoad.testNoLongFrame, TestTrips.testTheWaysAreWorkedOutALittleEachFrame, TestWayGrows.testAWayByRoadWorkedOutBeforehand, TestTrips.testThePartsAreTheWholeWay]
    Given the ways by road are the same each time
    Then they are worked out once, a little each frame, while the wagons are loaded for the first time

  Scenario: A field at any angle  [TestFieldAccess.testAFieldAtAnAngle, TestSiloByRoad.testAFieldTurnedOnTheMap]
    Given a field anywhere on the map, turned as the land lies
    Then its crew drives as on any field, the network seen from there

  Scenario: Who has driven on by road is in nobody's way  [TestRoundByRoad.testWhoHasDrivenOnIsInNobodysWay, TestRoundByRoad.testOffTheFieldToWhereTheRoadBegins]
    Given a full one that leaves the field
    Then an empty one that comes in later takes its way as if that one were gone

  # (decided by the user, 2026-12-14; until then 40 km/h for everyone)
  Scenario: As fast as set in AutoDrive  [TestSiloByRoad.testAsFastAsSetInAutoDrive, TestGameVehicle.testItsSpeedByRoadIsTheOneSetInAutoDrive]
    Given each vehicle has its speed limit in AutoDrive (the vehicle's own top speed, unless the player has changed it)
    Then by road it drives no faster than that, and slower in bends by itself
    And how long the way takes is reckoned with that speed

  @wanted
  Scenario: A silo one has to reverse to  [wanted]
    Given the marker is reached in reverse only
    Then the full one backs up to it

  @wanted
  Scenario: Several fields by one road network  [wanted]
    Given crews on several fields, each with its own track to the road
    Then their unloaders share the road and the silo
