Feature: The wagon at the pipe is full, the next one takes over (lesson 5: driving together)
  Agreed before (features/unloader_handover, handover_point): the full one turns off into the harvested ground, the next
  one takes over at the pipe, and the chopper does not have to stop for it. The user (2026-12-12): both unloaders stay
  with the chopper, the next one right behind the one at the pipe.

  In a row: the one at the pipe pulls out to the side while the pipe still fills it (it reaches 14 m). The next one
  drives past it on the inside, up to the pipe, and the pipe turns over to it. Then the full one drives off.
  At the end of a row: the full one drives straight on and off, only the next one turns with the chopper.

  Where they change is worked out beforehand: the last place before the wagon would be full.

  Background:
    Given a field with its headland harvested, 3 rounds of 7.5 m, a 4 m strip of grass round it and a gate to the road
    And 10 litres of maize on every square metre
    And a chopper that harvests at 10 km/h and two unloaders, each a Fendt 1050 with a Cargos 750 (44500 litres)

  Scenario: In a long row the chopper harvests on while they change  [TestChangeWagons.testInALongRowTheChopperHarvestsOn]
    Given a bed 45 m wide and 200 m long
    When the first wagon gets full
    Then the second one takes over within the row
    And the chopper goes on harvesting at its full speed
    And the first one leaves at least 90 percent full

  Scenario: The whole bed is in the wagons  [TestChangeWagons.testTheWholeBedIsInTheWagons]
    Given a bed 45 m wide and 170 m long
    When the whole bed is harvested
    Then all of the maize is in the two wagons, none beside them
    And nobody drove through standing maize, touched another, broke rule A or left the field except through the gate

  Scenario: Where the sides are short they change at a corner  [TestChangeWagons.testWhereTheSidesAreShortTheyChangeAtACorner]
    Given a spiral of 80 m by 90 m
    When the first wagon would be full within the next side
    Then it drives on at the corner before and off the field
    And only the second one drives round the corner with the chopper
    And all of the maize is in the two wagons, none beside them
    And nobody drove through standing maize, touched another, broke rule A or left the field except through the gate

  Scenario: The full one drives out of the gate  [TestChangeWagons.testTheFullOneDrivesOutOfTheGate]
    Given the gate on any side of the field
    When the first one is full
    Then it drives to the gate over harvested ground and out onto the road

  Scenario: The last place before it would be full  [TestRowsChanges.testTheLastPlaceBeforeItWouldBeFull]
    Given the wagon would be full 170 m into a row of 200 m, too near its end to change there
    Then they change further back in the same row
    And where a row is too short to change in it, they change at the end of a row

  # (2026-12-15: 230x180, Axion 960 + Cargos 760: it turned with 99 % and was full right after the turn, the crew stood)
  Scenario: At the end of the row where there is no room in it  [TestRowsChanges.testAtTheEndOfTheRowWhereThereIsNoRoomInIt]
    Given the wagon would be 98 percent full at the end of a row, and the row is too short to change in where it is
    Then the next one takes over at the end of that row, the full one does not turn into the next one

  Scenario: No change where one wagon is enough  [TestRowsChanges.testNoChangeWhereOneWagonIsEnough]
    Given the first wagon holds the whole field
    Then nobody changes

  Scenario: More maize than expected  [TestChangeWagons.testMoreMaizeThanExpected]
    Given 12 percent more maize stands than was reckoned with
    When the first wagon is full before the next one is at the pipe
    Then it drives off at once, and the chopper waits until the next one is there
    And none of the maize is lost

  # (2026-12-15: reckoned 99.85 % full at the end of a row it was full 0.5 m before it, the crew stood in its turn)
  Scenario: Not full just before the end of a row  [TestChangeWagons.testNotFullJustBeforeTheEndOfARow, TestHeadland.testOutOverTheEdgeOnTheSecondRound]
    Given nobody is behind the one at the pipe, and as reckoned its wagon would be all but full at the end of the row
    Then it counts as full where it begins to fall back into its bend, and the next one takes over there
    And it is not full a few metres before the end of the row, with the crew already turning

  # The full one unloads and comes back, the places worked out again on the way: silo_trips.feature
