Feature: AutoDrive has a destination on each part of a field
  A player who has parted a field wants to send vehicles to one part of it, by AutoDrive as well (the user, 2026-12-20). The Lotse
  knows the parts from the ground, so it makes the destinations, in a folder of their own: "Felder" (English: "Fields"). They lie
  on the field, on a way of their own drawn properly (the user, the same day: not on the road, reached from both sides, left to both).

  Scenario: Each part has its destination  [TestFieldTargets.testEachPartHasOne, TestFieldTargets.testOnlyPartsOfAField]
    Given field 13 parted into 13a, 13b and 13c, and field 5 as the map has it
    Then there are the destinations "Feld 13a", "Feld 13b" and "Feld 13c"
    And none is made for field 5

  Scenario: A rig stands there with all of it on the field  [TestFieldTargets.testOnTheField]
    Given a way from the road onto the field, along its edge and back to the road
    Then the destination is at the end of the straight piece along the edge
    And a rig 18 m long that stands there is on the field with all of it, in a straight line

  Scenario: From both sides, to both sides  [TestFieldTargets.testFromBothSidesToBothSides, TestFieldTargets.testAOneWayRoad]
    Given a road with a lane for each direction
    Then one gets there from either direction, and away again in either, by AutoDrive's own rule for turns
    And from a road with one direction only, from that one and on in that one

  Scenario: It is drawn properly  [TestFieldTargets.testGentleBends, TestFieldTargets.testBesideWhatIsThere]
    Then no bend is tighter than 13 m, so that every rig of the user can drive it, and it leaves and joins the lanes along them
    And it does not run over other ways on the field, nor over another field
    And who drives by does not take it for a short cut: AutoDrive avoids it unless it is where he wants to go

  Scenario: Something is in the way  [TestFieldTargets.testSomethingInTheWay]
    Given a tree or a building where the way would be
    Then the way is made at another place along the field

  Scenario: No place for it  [TestFieldTargets.testNoRoadNear]
    Given a part without a road near it, or without room for the way
    Then it gets no destination, and the log says which part that is

  Scenario: At the user's fields  [TestFieldTargets.testTheUsersNetwork]
    Given the user's road network and some parts of his fields
    Then each has a destination on it, from both sides and to both sides

  Scenario: A destination the player has made himself  [TestFieldTargets.testHisOwn, TestFieldTargets.testHisOwnInAFolder]
    Given the player has made "Feld 13c" himself
    Then there is no second one, and his stays as it is, with its way
    And if he has sorted it into no folder yet, it goes into the folder of the fields
    And the Lotse never deletes it

  Scenario: The field is parted in another way, or put together again  [TestFieldTargets.testPutTogetherAgain, TestFieldTargets.testPartedInAnotherWay, TestFieldTargets.testItStaysWhereItIs]
    Then a destination the Lotse has made for a part that is none any more goes, and its way with it: the network is as it was before
    And one that is not on its part any more is made anew
    And all others stay as they are

  Scenario: The player draws on  [TestFieldTargets.testHeDrewOn]
    Given the player has joined a way of his own to one the Lotse has made
    When the part is none any more
    Then the destination goes, the way stays

  Scenario: The network or the list changes meanwhile  [TestFieldTargets.testChangedMeanwhile]
    Given the player changes AutoDrive's network while the Lotse works out the ways
    Then nothing is done, and it looks anew

  Scenario: The fields are not known  [TestFieldTargets.testNoFieldsKnown]
    Then nothing is changed

  Scenario: The crews do not take it for a road  [TestFieldTargets.testHiddenFromTheCrews, TestGameFieldTargets.testAFieldParted]
    Then the network the crews drive by is the one without these ways

  Scenario: No silo  [TestSilos.testAFieldTargetIsNoSilo]
    Given a destination of a field nearer to a silo than the one where the crop is unloaded
    Then the crews unload at the other one all the same

  Scenario: In the game  [TestGameFieldTargets]
    Given AutoDrive is running, and the player parts a field
    When the Lotse has looked at the ground again
    Then the destinations are in AutoDrive's list, in their folder, and their ways in its network
    And after saving and loading the Lotse still knows what it has made
    And without AutoDrive, or with several players, nothing happens
