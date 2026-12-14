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

  Scenario: A track the rig can drive  [TestFieldAccess.testTheRigCanDriveTheTrack]
    Then no bend of the track is tighter than the rig can drive with its wagon

  Scenario: Room to wait off the road  [TestFieldAccess.testRoomToWaitOffTheRoad, TestRoundByRoad.testBackFromWhereItWaits]
    Given an empty one comes back and its crew has no place for it yet
    Then it stands on the track with all of it off the road, and the full one gets out past it

  Scenario: The road goes before the track  [TestFieldAccess.testTheRoadGoesBeforeTheTrack]
    Given the track is part of the network, as one recorded by hand
    Then where it meets the road whoever is on the road goes first

  Scenario: A field at any angle  [TestFieldAccess.testAFieldAtAnAngle]
    Given a field anywhere on the map, turned as the land lies
    Then its crew drives as on any field, the network seen from there

  Scenario: Who has driven on by road is in nobody's way  [TestRoundByRoad.testWhoHasDrivenOnIsInNobodysWay, TestRoundByRoad.testOffTheFieldToWhereTheRoadBegins]
    Given a full one that leaves the field
    Then an empty one that comes in later takes its way as if that one were gone
