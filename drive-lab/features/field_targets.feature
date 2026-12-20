Feature: AutoDrive has a destination for each part of a field
  A player who has parted a field wants to send vehicles to one part of it, by AutoDrive as well (the user, 2026-12-20). The Lotse
  knows the parts from the ground, so it makes the destinations, in a folder of their own: "Felder" (English: "Fields").

  Scenario: Each part has its destination  [TestFieldTargets.testEachPartHasOne, TestFieldTargets.testOnlyPartsOfAField]
    Given field 13 parted into 13a, 13b and 13c, and field 5 as the map has it
    Then there are the destinations "Feld 13a", "Feld 13b" and "Feld 13c"
    And none is made for field 5

  Scenario: Where it lies  [TestFieldTargets.testNearestToTheEdge, TestFieldTargets.testNoDeadEnd, TestFieldTargets.testNotOnAnotherField, TestFieldTargets.testOneForEachPoint, TestFieldTargets.testTheUsersNetwork]
    Then it is the point of the network nearest to the edge of that part
    And AutoDrive gets there forwards and away again by its own rule for turns
    And it is on no other field, and no other destination is on that point
    And no point of the network is made, moved or deleted for it

  Scenario: No road near a part  [TestFieldTargets.testNoRoadNear]
    Given a part without such a point within 90 m of its edge
    Then it gets no destination, and the log says which part that is

  Scenario: A destination the player has made himself  [TestFieldTargets.testHisOwn, TestFieldTargets.testHisOwnInAFolder]
    Given the player has made "Feld 13c" himself
    Then there is no second one, and his stays on its point
    And if he has sorted it into no folder yet, it goes into the folder of the fields
    And the Lotse never deletes it

  Scenario: The field is parted in another way, or put together again  [TestFieldTargets.testPutTogetherAgain, TestFieldTargets.testPartedInAnotherWay, TestFieldTargets.testItStaysWhereItIs]
    Then a destination the Lotse has made for a part that is none any more goes
    And one whose part lies somewhere else now is made anew there
    And all others stay as they are

  Scenario: The fields are not known  [TestFieldTargets.testNoFieldsKnown]
    Then nothing is changed

  Scenario: No silo  [TestSilos.testAFieldTargetIsNoSilo]
    Given a destination of a field nearer to a silo than the one where the crop is unloaded
    Then the crews unload at the other one all the same

  Scenario: In the game  [TestGameFieldTargets]
    Given AutoDrive is running, and the player parts a field
    When the Lotse has looked at the ground again
    Then the destinations are in AutoDrive's list, in their folder
    And after saving and loading the Lotse still knows which ones it has made
    And without AutoDrive, or for a player who does not host the game, nothing happens
