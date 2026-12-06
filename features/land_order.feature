Feature: Lands start outside-in
  Decided by the user on 2026-12-06. Inside the headland the rows are split into one land per chopper, so that the
  whole field is done as early as possible. Each chopper starts its land at the long edge that borders the
  harvested headland and works toward the middle of the field, toward the neighbouring land. So every row it drives
  has a free side for its unloader: the headland or its own row before. Two one-lane cuts side by side, with no
  free side for either unloader, never happen.
  With 3 or 4 choppers a land in the middle borders no harvested edge: it opens with one cut in its own middle and
  then works bed-wise around that cut, each next row on the other side of it, so after the opening cut every row has
  a harvested row beside it.
  Where two lands meet, their last rows are driven one behind the other (the same way, at least 25 m apart) or one
  after the other, never towards each other on neighbouring rows.
  Rows still alternate direction, with the turns on the headland.
  The course is the real field course (FieldCourse); "harvested" runs it with one HarvestTeam per chopper (FieldSim,
  the same mod code as in the game): choppers 7.5 m working width, 3 headland rounds asked for (rounded up to a
  multiple of the number of choppers).

  Scenario Outline: Where each land starts
    Given a field course of 600 m by 200 m for <n> choppers
    Then the lands that start at the headland and work toward the middle of the field are <outside>
    And the lands that open with a cut in their own middle are <middle>
    And every chopper drives its rows in alternating directions

    Examples:
      | n | outside | middle |
      | 1 | 1       | none   |
      | 2 | 1, 2    | none   |
      | 3 | 1, 3    | 2      |
      | 4 | 1, 4    | 2, 3   |

  Scenario Outline: A middle land goes round its opening cut
    Given a field course of <w> m by <h> m for <n> choppers
    Then after its opening cut every row of a middle land lies next to a row it harvested before, each on the other side of the opening cut than the one before

    Examples:
      | w   | h   | n |
      | 600 | 200 | 3 |
      | 600 | 300 | 3 |
      | 600 | 300 | 4 |
      | 900 | 300 | 4 |

  # Measured at the chopper while it drives a row (not in the turns, more than 5 m): one working width to its left or right
  # the ground was harvested before it got there.
  Scenario Outline: Every row a chopper drives has a free side, except the one opening cut of a middle land
    Given a field of <w> m by <h> m
    And <n> choppers with one unloader each harvest it in lands
    When the field has been harvested
    Then beside every row a chopper drove one side was harvested, except the opening cut of a middle land

    Examples:
      | w   | h   | n |
      | 300 | 150 | 2 |
      | 600 | 200 | 2 |
      | 900 | 300 | 2 |

  # With more than 2 choppers and rows of 400 m or more the innermost chopper cuts the cross lane and leaves the rest
  # of its headland round (half of one long side) for the very end (field_three_choppers.feature). The first row of
  # the land at that edge runs beside it: there its outer side is standing crop until the lane. Open, for the user
  # to decide; until then that stretch is the only other exception.
  Scenario Outline: With the cross lane every row has a free side, except the opening cut of a middle land and beside the rest of the innermost round
    Given a field of <w> m by <h> m
    And <n> choppers with one unloader each harvest it in lands
    When the field has been harvested
    Then beside every row a chopper drove one side was harvested, except the opening cut of a middle land and the first row beside the rest of the innermost round

    Examples:
      | w   | h   | n |
      | 600 | 200 | 3 |
      | 900 | 300 | 4 |

  Scenario Outline: No chopper drives a row next to a row another chopper drives at the same time, unless one behind the other where two lands meet
    Given a field of <w> m by <h> m
    And <n> choppers with one unloader each harvest it in lands
    When the field has been harvested
    Then two choppers on neighbouring rows at the same time always drove the same way, the one behind at least 25 m back
    And no chopper drove a row next to the opening cut of a middle land while that was being cut

    Examples:
      | w   | h   | n |
      | 300 | 150 | 2 |
      | 600 | 200 | 2 |
      | 900 | 300 | 2 |
      | 600 | 200 | 3 |
      | 900 | 300 | 4 |
