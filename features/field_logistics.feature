Feature: Unloaders take the harvest to the silo and take turns at the choppers
  Three choppers harvest a 600 m by 200 m field as in field_three_choppers.feature. A road runs around the
  field 5 m from its edge with one lane in each direction (right-hand traffic, like an AutoDrive network), and
  from it a two-lane road leads to a silo. Between the field edge and the road is a 5 m strip.
  An unloader is full after about 2 minutes at the pipe (400 m of harvesting at 12 km/h). It drives to the silo
  on the road at up to 40 km/h, unloads there in 60 seconds and comes back.
  All unloaders form one pool: whichever is needed next goes to whichever chopper needs one next.
  Simulated with the same mod code as in the game; only physics, the field, the road and the silo are simulated.
  The result to look at is the animation of the whole field (results/) with 6, 9 and 15 unloaders (2, 3 and 5 per
  chopper); the scenarios check the rules. Estimate for 2000 m: an unloader is away for about 6.5 minutes, so 4 to 5
  per chopper are needed; with 2 or 3 per chopper the choppers wait, but every other rule must still hold.

  Background:
    Given a field of 600 m by 200 m with a road around it 5 m from the edge
    And 3 choppers harvest it in lands
    And an unloader is full after 400 m of harvesting
    And unloading at the silo takes 60 seconds
    And a silo 2000 m away
    And 15 unloaders, 5 per chopper

  # Driving to the silo and back ------------------------------------------------------------------------------

  @pending
  Scenario: Only a full unloader leaves its chopper
    When the field has been harvested
    Then every unloader left its chopper only when it was full or the chopper had finished

  @pending
  Scenario: Off the field only on the road
    When the field has been harvested
    Then off the field the unloaders drove only on the road and across the strip between field and road
    And on the road they kept to the right-hand lane, except to cross it

  # The way to the silo is chosen over the whole road, in both directions, not from the nearest road point.
  Scenario: The fastest way to the silo, in either direction
    Given a full unloader on the far side of the field from the silo road
    When it plans its way to the silo
    Then it compares entering the road in both directions, also across the near lane
    And it takes the way with the shortest driving time
    And its way across the field to the road only crosses harvested ground

  Scenario: The fastest way back to the chopper, in either direction
    Given an empty unloader at the silo
    When it is called to a chopper on the far side of the field
    Then it takes the way with the shortest driving time to the chopper
    And it leaves the road where its way to the chopper is shortest

  Scenario: Choosing the way costs no frame time
    Then the distances from every road point to the silo and back are computed once
    And choosing the way of one unloader takes less than 1 millisecond

  # Traffic -------------------------------------------------------------------------------------------------

  @pending
  Scenario: No traffic jam: unloaders pass each other on the road
    When the field has been harvested
    Then oncoming unloaders passed each other on their own lanes
    And unloaders on the same lane kept at least 15 m between them
    And no unloader stood still on the road
    And no unloader waited for another one at the silo for longer than 60 seconds

  # Waiting ---------------------------------------------------------------------------------------------------

  @pending
  Scenario: Unloaders that are not needed wait beside the field, not on the road and not on the crop
    When the field has been harvested
    Then every waiting unloader stood in the strip between field and road or on the harvested headland
    And waiting unloaders were never closer than 5 m to each other

  @pending
  Scenario: The waiting unloader is close to the chopper that needs it next
    When the field has been harvested
    Then a called unloader needed on average less than 60 seconds to reach its chopper

  # Taking turns ---------------------------------------------------------------------------------------------

  # Not a straight line: the way the unloader will really drive (across the harvested field only, on the road in
  # either direction, into a cut only from the start of its row). A straight-line guess sends it too late.
  @pending
  Scenario: The time to the chopper is estimated along the real way
    Given an unloader waiting beside the field and a chopper in a cut through standing crop
    When the dispatcher estimates how long the unloader needs to get to the chopper
    Then the estimate is the driving time along the way it will take, within 20 percent
    And estimating costs no frame time worth mentioning (at most a few field floods per second for all choppers)

  @pending
  Scenario: The replacement is there before the unloader at the pipe is full
    When the field has been harvested
    Then the handover from the full unloader to the next one took the chopper no more than 2 m without an unloader at its pipe

  @pending
  Scenario: Every rule from the field without logistics still holds
    When the field has been harvested
    Then no unloader drove through standing crop for longer than 2 seconds
    And no two unloaders were ever closer than 5 m to each other on the field, except at the handover
    And the outer chopper always stayed in front on the headland

  # Fewer unloaders: the choppers wait, nothing else changes -----------------------------------------------------

  @pending
  Scenario Outline: With fewer unloaders the choppers wait, but there is still no jam
    Given <unloaders> unloaders instead
    When the field has been harvested
    Then no unloader stood still on the road
    And unloaders on the same lane kept at least 15 m between them
    And every waiting unloader stood in the strip between field and road or on the harvested headland
    And no unloader drove through standing crop for longer than 2 seconds

    Examples:
      | unloaders |
      | 6         |
      | 9         |

  # The handover in the double cut of a pair ---------------------------------------------------------------------
  # Lands are opened in pairs (field_three_choppers.feature): the first cut is two working widths (15 m) wide, but
  # only behind the second chopper; between the two choppers of the pair only the first chopper's row is cut.
  # Unloaders are 3 m wide in the simulation (in the game the mod reads the width of the vehicle).
  # While opening the pair both unloaders drive behind their choppers, each in its chopper's row.

  @pending
  Scenario: At the second chopper of the pair the next unloader passes in the other row
    Given the second chopper of a pair in the double cut and its unloader nearly full
    Then the next unloader comes up beside the full one in the other row of the double cut
    And it takes over at the pipe without the chopper stopping

  @pending
  Scenario: At the first chopper of the pair the two unloaders pass side by side in its row
    Given the first chopper of a pair in the double cut and its unloader will be full within the next 60 m
    Then the next unloader comes up the first chopper's row past the second chopper
    And the full one makes room: it moves over to the side of its row or backs a few metres into the double-wide part
    And the next one passes it; it is tight only on the short stretch between the two choppers
    And the two keep at least 0.5 m apart sideways
    And neither of them drives more than 0.5 m into the standing crop
  # Decided: in the cut the full unloader cannot turn round; it follows to the end of the row, however far that is
  @pending
  Scenario: The full unloader follows to the end of the cut, then leaves
    Given a full unloader behind the active one in the double cut
    Then it follows behind the active one at least the agreed distance back
    And at the end of the row it leaves over the headland to the road
    And it never drives on standing crop
  # Later, if following to the end of the row is not good enough: out of the cut through a loop the chopper cuts
  # into standing crop it has to harvest anyway. This happens only once per land, in its first row.
  @pending @later
  Scenario: The full unloader leaves the cut through a loop
    Given a full unloader behind the next one in a cut through standing crop
    Then the chopper has cut a loop beside the cut before, preferably into its own land
    And into the neighbouring land only where its own land leaves no room for the loop
    And the full unloader drives round the loop until it faces back down the cut
    And it drives down the harvested cut to the headland and on to the road
    And it never drives on standing crop