Feature: The first cut between two beds (lesson 5: driving together)
  Several choppers: the field is split into beds, one each (field_pattern.feature). At the first cut between two beds the
  maize stands on both sides: no side is free, the unloader drives behind the chopper, in a lane as wide as the header.
  Decided by the user (2026-12-13): is the wagon full in the middle of that lane, the chopper stops for a moment, the full
  one stands at the side of the lane, the empty one drives past it to the pipe, and the full one follows them to the end
  of the cut and drives off the field there. Nobody reverses.

  To let that happen without manoeuvring they drive offset from the start, each on its own side of the lane.
  A chopper loads a wagon behind it only with about 5 m between the two (notes/pipe-reach.md). So this one drives closer
  than rule A asks for: the mod drives both, and keeps 3.5 m. Rule A holds for everyone else.

  Background:
    Given a field split into two beds, the headland harvested, 3 rounds of 7.5 m, and nothing cut in the other bed
    And a chopper with a 7.5 m header and two unloaders, each a Fendt 1050 with a Cargos 750 (44500 litres)

  Scenario: The pipe loads a wagon behind the chopper  [TestPipeBehind.testStraightBehindUpToTheTriggersEnd, TestPipeBehind.testBesideAsBefore]
    Then a wagon straight behind is loaded as long as its box begins 18 m behind where the pipe turns, or nearer
    And beside the chopper it is loaded up to 14 m to the side, as before

  Scenario: The first cut is harvested into the wagon behind  [TestOpeningCut.testTheFirstCutGoesIntoTheWagonBehind]
    Given beds 60 m wide and 200 m long
    When the chopper cuts along the bed that still stands
    Then all of it is in the wagon, none beside it
    And nobody drove through standing maize, touched another, broke rule A or left the field

  Scenario: Full in the middle of the lane  [TestOpeningCut.testFullInTheMiddleOfTheLane]
    Given the first wagon is full after 100 m of it
    When it is full
    Then the chopper stops, the empty one drives past the full one to the pipe, and the chopper harvests on
    And the full one follows them to the end of the cut and drives off the field
    And nobody reversed but the chopper where it turns

  Scenario: A lane one header wide on the free side  [TestOpeningCut.testChangingWhereTheStripIsNarrow]
    Given beside the row only one round is cut: there is no room for two unloaders next to each other
    When the wagon at the pipe is full there
    Then it drives on ahead, down the strip and off the field, and the next one moves up to the pipe

  Scenario: The whole bed  [TestOpeningCut.testTheWholeBedNextToAStandingOne]
    Given beds 60 m wide and 300 m long
    Then all of the bed is harvested into the wagons, none beside them
    And nobody drove through standing maize, touched another, broke rule A or left the field except through the gate
