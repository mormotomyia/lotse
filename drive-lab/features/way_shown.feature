Feature: The player sees where the rig they sit in will drive
  Up to 0.1.0.0 the Lotse showed nothing of its ways in the game, only texts (the order window, the list of rigs). Decided by the
  user (2026-12-18): a line in the terrain and the way on the map, both only for the rig they sit in; forwards in one colour,
  backwards in another. work.Way says what is shown (where the rig is on its way, the pieces ahead, on the map); the mod's
  scripts/WayShow.lua only draws it: debug lines in the terrain, and on the big map and the minimap as the game puts its icons there.

  Scenario: The next 100 m in the terrain  [TestWay.testTheLineIsTheNext100m, TestWay.testItBeginsWhereTheRigIs]
    Given the player sits in a rig the Lotse drives
    Then a line lies on the ground along where it will drive, from where it is now up to 100 m on
    And what it has driven already is not shown

  Scenario: Forwards and backwards in their own colours  [TestWay.testBackwardsIsAPieceOfItsOwn]
    Given its way goes on backwards after a stop (a turn at the end of a row)
    Then the backwards part is a piece of its own, drawn in the colour for backwards

  Scenario: The whole way on the map  [TestWay.testTheMapHasTheWholeWay, TestWay.testTheWayToItsPlace]
    Given the player sits in a rig the Lotse drives
    Then the big map and the minimap show the whole way it is on now, from where it is to its end
    And a rig on its way to its place shows that way, not the one it will drive after it

  Scenario: Only the rig the player sits in  [TestWay.testOnlyTheRigTheySitIn, TestWay.testNothingWhereNothingIsDriven, TestWay.testNothingForAPausedRig, TestGameWay.testNothingWhereNothingIsDriven]
    Given the player sits in one rig of the order
    Then only its way is shown, not the others'
    And nothing is shown when they sit in no rig of the Lotse, in a paused one, or one that has arrived

  Scenario: It lies where the rig drives on the map  [TestWay.testItLiesOnTheMap]
    Given a field that lies turned on the map
    Then the line lies where the rig really drives, not in the field's own frame

  Scenario: Showing it costs next to nothing  [TestWay.testFewPoints, TestGameWay.testItIsDrawn, TestGameWay.testOnlyAFewTimesASecond, TestGameWay.testTheGameDrawsItsMapSo]
    Then the line has a point every metre, the map one every 5 m, and both are only worked out anew a few times a second
    And the game's map and minimap still draw as before, the way only on top of the map, under the icons
