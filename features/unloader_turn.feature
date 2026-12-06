Feature: The unloader turns by itself and is never in the chopper's way
  The unloader's target is not a point but a pose: where it should stand, which way it faces and how its
  rig (tractor and trailer) is positioned. It plans the way there itself, using the turning circle and the
  maximum articulation angle of its rig.

  # Turning within a land (back and forth) ----------------------------------------------------------------

  Scenario: The unloader's target is a pose, not a point
    Given the chopper harvests a row and the unloader drives beside it
    Then the unloader's target has a position and a heading

  Scenario: Turning within a land: the unloader turns by itself and drives back in its own track
    Given the chopper has harvested the first row of a land
    And the unloader has followed it in the lane behind it
    When the chopper turns at the headland into the neighbouring row
    Then the unloader's target is beside the chopper on the harvested side, at the start of the next row
    And the target points in the driving direction of the next row
    And the unloader turns on the harvested headland with the turning circle of its rig
    And afterwards it drives back at most 1 m beside the track it came on

  Scenario: While turning, the unloader is never in the chopper's way
    Given the chopper has harvested the first row of a land
    When the chopper turns at the headland into the neighbouring row
    Then the unloader never comes closer than 5 m to the chopper
    And it only drives on harvested ground

  # A chopper has no tank: it does not harvest without the unloader at its pipe.
  Scenario: The chopper waits at the start of the next row until the unloader has turned
    Given the chopper has harvested the first row of a land
    When the chopper has finished its turn before the unloader
    Then the chopper harvests at most 2 m without the unloader at its pipe
    And the unloader's own turn keeps 5 m away from where the chopper waits
    And afterwards the unloader drives beside the chopper, at no more than 40 km/h

  # Sharp corner on the headland --------------------------------------------------------------------------
  # The chopper drives a sharp corner as a 3-point turn (chopper_corner.feature). The unloader may leave the
  # field next to the outermost headland; further in it pulls out onto the already harvested outer ring.

  Scenario: On the headland the unloader follows the chopper until shortly before the corner
    Given the chopper is harvesting the outermost headland
    When the next corner is still 40 m away
    Then the unloader follows behind the chopper

  Scenario: Shortly before the corner the unloader pulls out and leaves the corner free
    Given the chopper is harvesting the outermost headland
    When the chopper drives its 3-point turn at the corner
    Then the unloader has pulled out at least 5 m to the outer side
    And it never comes closer than 5 m to the chopper
    And from where it waits it drives forwards only to the chopper's pipe on the next side

  Scenario: After the corner the unloader follows the chopper again
    Given the chopper is harvesting the outermost headland
    When the chopper has driven its 3-point turn at the corner
    Then the chopper harvests at most 2 m of the next side without the unloader at its pipe
    And the unloader did not reverse
    And 30 m along the next side the unloader follows behind the chopper again
    And the unloader was never more than 10 m outside the field
  # Decided by the user (2026-12-06): the chopper finishes its corner turn without an unloader at its pipe; the next
  # unloader takes over at the start of the next side.
  # Measured (300 m x 150 m, 2 choppers x 3 unloaders, v42): the full unloader left in the middle of the corner turn,
  # the next one waited 48 m back for the turn to end and the chopper waited for it: both stood for 48 minutes.
  Scenario: The unloader leaves in the corner turn: the chopper finishes its turn without it
    Given the chopper is harvesting the outermost headland
    And its unloader leaves full as the chopper starts its 3-point turn at the corner
    When the chopper has had 60 seconds for its turn
    Then the chopper has finished its 3-point turn
    And after its turn it harvested at most 2 m without an unloader at its pipe
    And after its turn the chopper's track starts anew, so the next unloader does not follow it through the turn
