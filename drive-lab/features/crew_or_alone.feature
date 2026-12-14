Feature: An unloader belongs to a crew, or it is on its way alone (lesson 5: driving together)
  Nothing in between (2026-12-13, after the last standstills were all about stragglers): whoever belongs to the crew is at
  the pipe or right behind the one there. The crew turns together, worked out beforehand, nobody follows later round the
  corner. Whoever comes back alone has a place where it will join, gives way like anyone, and belongs to the crew only
  from the moment it has come up behind it.

  Background:
    Given a chopper with two unloaders and a third one that comes back from the yard

  Scenario: It joins in a row, not in a turn  [TestCrewOrAlone.testItJoinsInARow]
    When it has come up behind the one at the pipe
    Then it belongs to the crew, and the turn at the end of the row is worked out with it

  # (one chopper alone on the field: with several they got in each other's way there)
  # (2026-12-13: in rows shorter than 100 m nobody ever came up in time before, the chopper stood for every change)
  Scenario: Short rows: it stands there waiting when they come  [TestCrewOrAlone.testInShortRowsItIsThereInTime]
    Given a spiral of 120 m by 130 m
    And the empty one stands beside the lane of a later row, waiting for the crew
    When the crew comes into that row
    Then it belongs to the crew from there on, and the turn at the end of the row is worked out with it
    And it stays where it is until the one at the pipe has gone by
    And the chopper hardly ever stands without a wagon: less than 15 s over the whole field

  # (one chopper alone on the field, as well)
  Scenario: It sets off in time  [TestCrewOrAlone.testItSetsOffBeforeTheChopperStands]
    Given the empty one stands in the yard and it is known where the one at the pipe will be full
    Then it waits beside the lane further on in the next row, where it need not pass the place the crew turns at
    Or it sets off for where the one at the pipe will be full, before that is full
    And it never only sets off when the chopper stands already, if it was empty half a minute before
    And if it is there before the crew it waits along the side on its lane, not across the others' way

  Scenario: Too late for this row  [TestCrewOrAlone.testNobodyFollowsRoundTheCorner]
    Given it has not come up before the crew turns
    Then it stops before the end of the row, out of the way of the turn
    And from there it drives to where the crew will be next

  Scenario: Where it wanted to go nobody comes any more  [TestCrewOrAlone.testItLooksForAnotherPlace]
    Given the crew has left the row it was to join them in
    When it stands straight and in nobody's way
    Then it works out another place and way from there, or drives to the yard if there is none
    And has its way ended in a bend, it drives straight on first until its wagon stands straight behind it

  Scenario: Nobody at the pipe  [TestCrewOrAlone.testTheNextOneTakesThePipe]
    Given the one at the pipe is full and gone before the next one has come up
    Then the chopper stands, and the next one comes to the pipe and belongs to the crew from then on
    And that holds close to the end of a row too, where one that is on its way alone stops otherwise

  # (2026-12-14, 900x300-4-near of tools/sweep_several.lua: the chopper turned with a full wagon and stood at the very beginning
  # of the next row without one. Nobody could get behind it there, and it kept the end of the field from all the others.)
  Scenario: They turn only with a wagon that lasts  [TestCrewOrAlone.testItDoesNotTurnWithAFullWagon, TestEnds.testWithAFullWagonItDoesNotAskForTheEnd, TestAlone.testItComesToTheStandingChopperInstead]
    Given nobody is behind the one at the pipe
    And that one would be full before the crew is out of the next turn and clear of the end of the field
    Then the full one drives off before the turn, and the chopper waits there for the next one
    And it does not ask for the end of the field until then, others turn or drive through there
    And one that was to join them in the next row comes to the standing chopper instead

  # (2026-12-14, one chopper, a bed of 120 m by 200 m, three unloaders: the first turns go 80 m across and take 35 s, not 20.
  # The empty one was in the crew's lane before them, stood there for them to come by, and they stood behind it.)
  Scenario: Where the next row is far away the turn takes longer  [TestAlone.testTheTurnToARowFarAwayTakesLonger, TestCrewOrAlone.testInAWideBedItIsNotThereBeforeThem]
    Given the next row is on the other side of a wide bed
    Then the empty one reckons with a longer turn, and comes into the crew's lane behind them, not ahead of them

  # (2026-12-14, fields 6, 29 and 36 of tools/sweep_several.lua: three standstills)
  Scenario: The one at the pipe turns already  [TestAlone.testItDoesNotJoinOnceTheFirstOneIsInItsBend]
    Given the one at the pipe is in its bend at the end of the row already
    When another one comes up behind it
    Then it does not belong to the crew in this row any more, it stops before the end and joins them later

  Scenario: Who waits on purpose is nobody to give way to  [TestAlone.testWhoWaitsForItsCrewHoldsNobodyUp]
    Given an empty one waits until its crew has come by
    When the one at the pipe comes to where their ways meet
    Then it drives on, though the empty one would be there first

  Scenario: Room to stand straight before the end of the row  [TestAlone.testItIsNotSentToTheVeryEndOfARow]
    Given the one at the pipe will be full just before the end of the row
    Then the empty one is not sent to a place from which it could not stand straight before the end of the field
