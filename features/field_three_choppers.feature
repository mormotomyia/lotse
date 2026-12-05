Feature: Three choppers with one unloader each on one field
  Simulated with the real field course and one HarvestTeam per chopper (the same mod code as in the game);
  only vehicle physics and the field are simulated.
  Choppers: 7.5 m working width, 12 km/h on the row, 10 km/h in the turn, turning circle 3.5 m.
  Unloaders: tractor with a 6 m turning circle.
  Every chopper first harvests its own headland ring (chopper 1 the outermost), then its land.
  The lands are opened in pairs: lands 1 and 2 start together at their common border, both choppers in
  neighbouring rows one behind the other (as on the headland), so the first cut through the standing crop is two
  working widths wide; then they work away from each other. With an odd number of choppers the last land starts
  at the field edge, next to the headland. Where two lands meet, the two choppers come towards each other; their
  last two rows are driven like the opening of a pair: the same way, one behind the other (the unloaders can drive
  on the outer sides, both are harvested by then), or one after the other.
  The rows are split into lands so that the whole field is done as early as possible.
  A chopper that has finished its land drives straight on out of its last row to the field edge, folds its header
  and is parked there; its unloader stops beside it.
  Small fields are not worth three choppers (one does them): the field is 600 m by 200 m.

  Background:
    Given a field of 600 m by 200 m
    And 3 choppers with one unloader each harvest it in lands

  # The outer chopper's unloader drives behind it in the outer ring's lane; the inner chopper's unloader drives
  # beside it in the same lane. So the inner team has to stay behind the whole outer team.
  # Measured along the outer chopper's course, while the inner chopper is moving. Entering the field is not
  # simulated: the unloaders start behind their choppers and are measured once their chopper has driven 25 m.
  Scenario: On the headland the outer chopper always stays in front
    When the field has been harvested
    Then on the headland no chopper ever came closer than 25 m behind the chopper on the next outer ring
    And no chopper ever got ahead of the chopper on the next outer ring

  Scenario: The unloader never runs away from its chopper
    When the field has been harvested
    Then no unloader was ever more than 50 m away from its chopper

  # On the first headlands the unloader may leave the field, e.g. to make room at a corner.
  Scenario: Leaving the field only next to the outermost headland
    When the field has been harvested
    Then no unloader was ever more than 10 m outside the field
    And no unloader was outside the field while its chopper was harvesting a land

  Scenario: No unloader drives through standing crop
    When the field has been harvested
    Then no unloader drove through standing crop for longer than 2 seconds

  # Passing each other closely is fine, oncoming or overtaking; driving at each other is not. Hard limit 5 m
  # (centre to centre); every time two unloaders come closer than 10 m is listed in the report and looked at.
  Scenario: The unloaders do not get in each other's way
    When the field has been harvested
    Then no two unloaders were ever closer than 5 m to each other

  # At a land border two choppers pass each other head-on only two rows (13.7 m) apart; an unloader in its
  # chopper's lane or in the row between them is then about 13.6 m from the other chopper. Agreed: that is fine.
  # Measured from the unloader to the chopper, while that chopper is harvesting.
  Scenario: No unloader comes close to another team's working chopper
    When the field has been harvested
    Then no unloader was ever closer than 13 m to another team's working chopper

  # A finished chopper with its header folded is just a vehicle standing there: 1 m between the nearest points is
  # enough. Measured with the outlines: chopper with folded header 3.3 m wide, 9 m long (5 m ahead of and 4 m
  # behind its position); unloader (tractor and wagon as one body for now) 3 m wide, 16 m long (4 m ahead, 12 m
  # behind).
  Scenario: Unloaders pass a parked chopper with room to spare
    When the field has been harvested
    Then no unloader ever came closer than 1 m to a parked chopper of another team

  Scenario: A finished chopper is parked at the field edge
    When the field has been harvested
    Then every chopper finally stands with its front at the field edge, in line with its last row
    And it did not cut on its way there
    And its unloader stands beside it

  Scenario: The whole field is harvested
    When the field has been harvested
    Then at least 98 percent is harvested


  # Opening the lands in pairs ----------------------------------------------------------------------------------

  @pending
  Scenario Outline: Which lands are opened in pairs
    Given a field course for <n> choppers
    Then the lands opened together in pairs are <pairs>
    And the lands that start at the field edge are <edge>
    And no land starts with a single cut through standing crop

    Examples:
      | n | pairs      | edge |
      | 1 | none       | 1    |
      | 2 | 1+2        | none |
      | 3 | 1+2        | 3    |
      | 4 | 1+2, 3+4   | none |

  Scenario: In the pair the front chopper always stays in front
    When the field has been harvested
    Then in the first row of a pair the second chopper never came closer than 25 m behind the first
    And it never got ahead of the first

  # Two 7.5 m headers on neighbouring rows 7.5 m apart would touch side by side and head-on: on neighbouring rows
  # only one behind the other, the same way, as when a pair opens. Head-on two choppers pass at least two rows
  # (13.7 m) apart.
  Scenario: Where two lands meet the last two rows are driven one behind the other
    When the field has been harvested
    Then two choppers on neighbouring rows at the same time always drove the same way, the one behind at least 25 m back
    And every row was harvested by exactly one chopper

  # Rows are whole: the lands can differ by up to one row. Stops for unloading come on top.
  Scenario: The lands are split so that the field is done as early as possible
    When the field has been harvested
    Then the first and the last chopper finished within the working time of one row of each other