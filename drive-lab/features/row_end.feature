Feature: The turn at the end of a row, the unloader to the other side (lesson 5: driving together)
  The chopper harvests rows up and down; the harvested ground is always on the same side of the field, so for the
  chopper it changes from left to right with every row. At the end of a row it turns into the next one, and the
  unloader has to get to the chopper's other side (chopper_escort.feature, unloader_position.feature).
  The chopper turns as agreed for the corners (chopper_corner.feature): forwards, reverse, forwards.
  The unloader's way round is planned (plan.Planner): forwards where there is room, reversing where not (the user,
  2026-12-07: reverse properly, do not avoid it).

  Background:
    Given 3 rows of 120 m, 7.5 m wide, harvested ground on one side and on the 22.5 m headland (3 rounds)
    And a 4 m strip of grass round the field that may be driven on
    And a chopper that harvests at 10 km/h and one unloader, a Fendt 1050 with a Cargos 750
    And the lab knows every square half metre of standing maize

  Scenario: Every row is harvested into the wagon  [TestRowEnd.testEveryRowIsHarvestedIntoTheWagon]
    When both have driven the 3 rows
    Then all of the maize is harvested and none of it beside the wagon
    And the unloader was on the harvested side in every row

  Scenario: Nobody drives through standing maize, touches the other or leaves the field  [TestRowEnd.testNobodyDrivesThroughStandingMaizeOrTouches]
    When both have driven the 3 rows
    Then neither the chopper nor the unloader ever was in standing maize
    And they never touched, and kept rule A's gap
    And neither was further out than the strip round the field

  Scenario: The chopper turns forwards, backwards, forwards  [TestRowEnd.testTheChopperTurnsInThreeMoves]
    Then at each end of a row the chopper reverses once, straight, at most 10 km/h

  Scenario: The chopper waits at the next row for the unloader  [TestRowEnd.testTheChopperWaitsBeforeTheMaizeForTheUnloader]
    Given the unloader's way round is longer than the chopper's
    Then the chopper stands before the maize of the next row until the pipe reaches the wagon
    And then harvests on

  Scenario: Who goes first in the turn is settled before they get there  [TestTurnOrder, TestRowEnd.testWhereItIsTightAnotherWayIsTriedAndNobodyWaitsForEver]
    Given both ways through the turn are known to the end
    Then for every place that only one of them fits in it is worked out beforehand who goes first, the quickest order
    And where there is no such order, another way round is planned
    And nobody waits for ever

  Scenario: A wide header and a wide headland  [TestRowEnd.testAWideHeaderOnAWideHeadland]
    Given a 10.5 m header and 3 rounds of headland, 31.5 m
    Then the unloader turns round without reversing
    And all of the maize is harvested into the wagon
