Feature: Two unloaders take turns row by row (lesson 5: driving together)
  With one unloader the chopper waits at every end of a row until it is round (row_end.feature). Decided by the user
  (2026-12-07, features/handover_point.feature): the next unloader waits ahead of the chopper where it will be needed,
  out of the way, and never drives behind the chopper or past it. Here that place is at the next row: it stands on the
  outer headland, across the rows, and only has to turn in beside the chopper.
  The one that comes out of the row leaves over the harvested ground, drives back along it and waits at the other end
  for the row after the next.

  Background:
    Given 4 rows of 120 m, 7.5 m wide, harvested ground on one side and on the 22.5 m headland (3 rounds)
    And a 4 m strip of grass round the field that may be driven on
    And a chopper that harvests at 10 km/h and two unloaders, each a Fendt 1050 with a Cargos 750
    And the lab knows every square half metre of standing maize

  Scenario: They take turns, and every row is harvested into a wagon  [TestTwoUnloaders.testTheyTakeTurnsAndEveryRowIsHarvestedIntoAWagon]
    When the 4 rows are harvested
    Then the first unloader was at the pipe in rows 1 and 3, the second one in rows 2 and 4
    And all of the maize is harvested and none of it beside the wagons

  Scenario: Nobody drives through standing maize, touches another or leaves the field  [TestTwoUnloaders.testNobodyDrivesThroughStandingMaizeOrTouches]
    When the 4 rows are harvested
    Then none of the three ever was in standing maize
    And they never touched, and kept rule A's gap
    And none was further out than the strip round the field

  Scenario: The next one is there before the chopper comes to the end of the row  [TestTwoUnloaders.testTheNextOneWaitsBeforeTheChopperComes]
    When the chopper comes to the end of a row
    Then the next unloader stands on the headland there, at least 5 m beside the chopper's way
    And it goes to the pipe forwards only

  Scenario: The chopper hardly waits  [TestTwoUnloaders.testTheChopperWaitsMuchLessThanWithOne]
    Then the chopper waits less than half as long at each end of a row as with one unloader

  Scenario: The next one comes too late: nobody is in its way, the chopper waits for it  [TestTwoUnloaders.testTheNextOneComesLate]
    Given an unloader is held up on its way to its next place for 60 s
    Then the chopper and the unloader at its pipe stay at the end of the row until it is there
    And then all goes on as ever

  Scenario: Who goes first is settled for all three together  [TestTurnOrder.testThreeWaysHaveOneOrder]
    Given the ways of all three through the turn are known to the end
    Then the order is worked out for the three at once, the quickest one for the chopper and the next unloader
    And nobody waits for ever

  @wanted
  Scenario: A wagon that gets full within a row  [wanted]
    When the wagon at the pipe will be full before the end of the row
    Then the next unloader waits beside the row where the wagon will be full, and takes over there

  @wanted
  Scenario: A full unloader drives to the silo and comes back  [wanted]
    When a wagon would not last for its next row
    Then it leaves the field, and the others go on without it
    And it takes its turn again when it is back
