Feature: The full unloader unloads and comes back (lesson 5: driving together)
  Two wagons are not enough for a field. The full one (change_wagons.feature) drives out of the gate, unloads, comes
  back empty and drives behind the one at the pipe again (the user, 2026-12-12).
  The ways are worked out row by row as they go, from how full the wagons really are and who is really there.

  Round the field everyone drives on the right: with the chopper (the maize on the right) on the inner lane, against it
  on the outer one. Where the chopper and its unloaders turn, nobody else drives in meanwhile.

  Background:
    Given a field with its headland harvested, 3 rounds of 7.5 m, a 4 m strip of grass round it and a gate to the road
    And 10 litres of maize on every square metre
    And a chopper that harvests at 10 km/h and two unloaders, each a Fendt 1050 with a Cargos 750 (44500 litres)
    And the road leads to a yard 80 m off, where a full wagon is empty after 20 seconds

  Scenario: The full one comes back empty  [TestSiloTrips.testTheFullOneComesBackEmpty]
    When the first one has unloaded
    Then it comes back through the gate and drives behind the one at the pipe, at rule A's gap
    And it takes over again when that one is full

  # It does not drive after the crew round the corners: where the crew turns it would have to wait each time.
  Scenario: It waits where the crew will come by  [TestSiloTrips.testItWaitsWhereTheCrewWillComeBy]
    Given a spiral of 120 m by 130 m
    When the empty one sets off and would not catch up with the crew in this row
    Then it drives to a later row, one it reaches before the crew does
    And it waits there on the harvested ground beside the unloaders' lane, clear of where the crew turns
    And once the one at the pipe has gone by, it drives in behind it

  Scenario: The full one out and the empty one in at the same time  [TestRound.testClearOfAnotherOnItsWay, TestSiloTrips.testOneOutAndOneInAtTheSameTime]
    Given the full one is on its way off the field, or will be soon
    When the empty one sets off
    Then it takes a way on which the two do not meet, as each knows where the other will be and when
    And where there is none it waits in the yard until there is one
    And in the yard everyone has a place of its own

  Scenario: Not needed any more, it stays in the yard  [TestSiloTrips.testNotNeededItStaysInTheYard]
    Given what still stands goes into the wagon at the pipe
    Then the other one stays in the yard, empty

  Scenario: The full one leaves from deep inside the spiral  [TestRound.testOffFromDeepInside, TestRound.testBackToALaneDeepInside]
    Given several rounds are cut, so there is much harvested ground round the maize
    Then it turns off straight from its lane, without driving out to the corner of the field first

  Scenario: A field of more than two wagons  [TestSiloTrips.testAFieldOfMoreThanTwoWagons]
    Given a spiral of 120 m by 130 m, 3.5 wagons of maize
    Then all of it is harvested into the wagons, none beside them
    And nobody drove through standing maize, touched another, broke rule A or left the field except through the gate

  Scenario: A bed of more than two wagons  [TestSiloTrips.testABedOfMoreThanTwoWagons]
    Given a bed 45 m wide and 260 m long
    Then all of it is harvested into the wagons, none beside them
    And nobody drove through standing maize, touched another, broke rule A or left the field except through the gate

  Scenario: The next one is not back yet  [TestSiloTrips.testTheNextOneIsNotBackYet]
    Given unloading takes so long that the next one cannot be back: 260 seconds on the spiral, 320 on the bed
    When the one at the pipe is full and the other one is not back
    Then the full one drives off at once
    And the chopper waits until the other one is at its pipe, and then harvests on
    And none of the maize is lost

  Scenario: The places to change are worked out again on the way  [TestSiloTrips.testThePlacesAreWorkedOutAgain]
    Given 11 percent more maize stands than was reckoned with
    Then the chopper harvests on to the end, with nobody blocked

  Scenario: One unloader alone  [TestSiloTrips.testOneUnloaderAlone]
    When it is full
    Then it unloads and comes back, and the chopper waits for it meanwhile

  Scenario: The gate on any side  [TestSiloTrips.testTheGateOnAnySide]
    Then the unloaders find out of every gate and back in

  @wanted
  Scenario: Several fields, a silo far away: how many unloaders  [wanted]
    Given the way to the silo takes longer than the next wagon lasts
    Then one more unloader is called
