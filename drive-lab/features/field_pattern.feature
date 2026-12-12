Feature: How a chopper works through a field: a spiral, or beds (lesson 5: driving together)
  Decided by the user (2026-12-12), in place of rows up and down next to each other:
  One chopper: a spiral, on all four sides, always tighter. The user's fields have no long and short side to speak of
  (less than 20 percent between them).
  Several choppers: the field is split into beds, one per chopper, so that each is long and narrow at the start (with 3
  choppers at least 3 times as long as wide).
  In a bed the chopper goes up the one long side, cuts nothing at the head end, and down the other long side: so there
  is more room to turn, for the unloaders too.
  In both the harvested ground is always on the outside: the unloaders stay on the same side all the time.

  Background:
    Given a field whose headland is harvested, 3 rounds of 7.5 m, and a 4 m strip of grass round it

  Scenario: The spiral: every side in turn, always tighter  [TestPattern.testTheSpiralGoesRoundAllFourSides]
    Given 60 m by 70 m of maize
    Then the chopper cuts along the right side, the far side, the left side and the near side, then the same further in
    And the harvested ground is on its left all the time
    And every square metre is cut once

  Scenario: In the middle of the spiral only the long sides  [TestPattern.testInTheMiddleOfTheSpiralOnlyTheLongSides]
    Given the maize left is less than 40 m wide
    Then the chopper cuts only its long sides, as in a bed

  Scenario: The bed: the long sides only  [TestPattern.testTheBedGoesUpOneLongSideAndDownTheOther]
    Given a bed 45 m wide and 150 m long
    Then the chopper cuts up the one long side and down the other, then the same further in
    And it cuts nothing along the short sides
    And every square metre is cut once

  Scenario: The corner of the spiral  [TestSpiral.testTheChopperTakesTheCornerForwardsBackwardsForwards]
    When the chopper has cut to the corner
    Then it drives on past it, reverses round once and drives forwards into the next side (chopper_corner.feature)

  Scenario: A spiral is harvested into the wagon  [TestSpiral.testASpiralIsHarvestedIntoTheWagon]
    Given a chopper and two unloaders
    When they have gone round twice
    Then all of the maize they came to is in the wagon at the pipe, none beside it
    And both unloaders stayed on the outside all the time
    And nobody drove through standing maize, touched another, broke rule A or left the field

  Scenario: A bed is harvested into the wagon  [TestBed.testABedIsHarvestedIntoTheWagon]
    Given a chopper and two unloaders, a bed 45 m wide and 150 m long
    When the whole bed is harvested
    Then all of the maize is in the wagon at the pipe, none beside it
    And nobody drove through standing maize, touched another, broke rule A or left the field

  Scenario: At the head end of a bed the unloaders go round without reversing  [TestBed.testTheUnloadersTurnForwardsOnly]
    Then neither unloader reversed

  Scenario Outline: The field split into beds, one per chopper  [TestPattern.testTheFieldIsSplitIntoBeds]
    Given <width> m by <length> m of maize and <n> choppers
    Then there are <n> beds side by side along the longer side, together the whole field
    And each is <ratio> times as long as wide or more

    Examples:
      | width | length | n | ratio |
      | 300   | 300    | 2 | 2     |
      | 300   | 300    | 3 | 3     |
      | 300   | 250    | 3 | 3     |
      | 200   | 400    | 2 | 4     |

  # Measured 2026-12-12: round the outermost corner a Fendt 930 or 1050 with a Cargos 750 needs 3 rounds of 7.5 m, the
  # Axion 960 and every Cargos 760 need 4.
  @wanted
  Scenario: As many rounds of headland as the unloaders need to turn  [wanted]
    Given an Axion 960 with a Cargos 760 and a 7.5 m header
    Then the chopper cuts 4 rounds of headland before the spiral begins

  @wanted
  Scenario: The first cut between two beds  [wanted]
    Given two beds side by side, both still standing
    Then no side is free for the unloader at the first cut between them
    And it drives behind the chopper there
