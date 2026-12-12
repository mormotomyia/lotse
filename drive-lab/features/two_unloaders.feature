Feature: Two unloaders stay with the chopper, at the end of a row too (lesson 5: driving together)
  Decided by the user (2026-12-12): they do not take turns row by row (real rows are much longer than that). Both stay
  with the chopper; at the end of a row both turn with it, round the turning chopper, and come back on its other side
  (row_end.feature). The second one drives behind the first one, which is at the pipe.

  Background:
    Given 3 rows of 190 m, 7.5 m wide, harvested ground on one side and on the 22.5 m headland (3 rounds)
    And a 4 m strip of grass round the field that may be driven on
    And a chopper that harvests at 10 km/h and two unloaders, each a Fendt 1050 with a Cargos 750
    And the lab knows every square half metre of standing maize

  Scenario: Both turn with the chopper, the first one fills  [TestTwoUnloaders.testBothTurnWithTheChopperAndTheFirstOneFills]
    When the 3 rows are harvested
    Then all of the maize is in the first unloader's wagon and none of it beside
    And in every row both were on the harvested side, the second one behind the first one

  Scenario: Round the chopper, forwards only  [TestTwoUnloaders.testBothDriveRoundTheTurningChopperForwards]
    When the chopper turns at the end of a row
    Then both unloaders drive round it without reversing

  Scenario: Nobody drives through standing maize, touches another or leaves the field  [TestTwoUnloaders.testNobodyDrivesThroughStandingMaizeOrTouches]
    When the 3 rows are harvested
    Then none of the three ever was in standing maize
    And they never touched, and kept rule A's gap
    And none was further out than the strip round the field

  Scenario: The second one costs the chopper no time  [TestTwoUnloaders.testTheSecondOneCostsTheChopperNoTime]
    Then the chopper is as soon at the end of the last row with two unloaders as with one

  Scenario: Who goes first is settled for all three together  [TestTurnOrder.testThreeWaysHaveOneOrder]
    Given the ways of all three through the turn are known to the end
    Then the order is worked out for the three at once, the quickest one for the chopper and the unloader at its pipe
    And nobody waits for ever

  @wanted
  Scenario: The wagon at the pipe is full within a row  [wanted]
    When the wagon at the pipe is full
    Then its unloader turns off into the harvested ground
    And the second one moves up to the pipe

  @wanted
  Scenario: A full unloader drives to the silo and comes back  [wanted]
    When it is back
    Then it drives behind the one at the pipe
