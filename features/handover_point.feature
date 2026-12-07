Feature: The next unloader waits at the handover point ahead of the chopper
  Decided by the user (2026-12-07): the place a chopper calls its unloader to must not go stale. The next unloader
  waits where the chopper will be when the unloader at the pipe is full: beside the chopper's way, on the harvested
  side, far enough out that the unloader at the pipe passes it. When the chopper comes level, the full one turns off
  into the harvested ground and the next one takes over at the pipe. It never drives behind the chopper or past it.
  Measured before (v60, 300 m x 150 m, 2 choppers x 3 unloaders): the next unloader drove to a place behind where the
  chopper was when it was called; the chopper turned and came towards it; it drove past the chopper to that place and
  back over the road, 17 times in 33 minutes.

  Background:
    Given a chopper harvests rows of 300 m at 3 m/s, its pipe on the harvested side
    And the unloader at its pipe is full in 40 seconds

  Scenario: The next unloader waits where the chopper will be when the one at the pipe is full
    Given the chopper is 50 m into its row
    When the next unloader is called from 60 m beside the row
    Then it drives to a place beside the chopper's way, on the harvested side
    And the chopper gets there between 30 and 70 seconds from now
    And it is ahead of the chopper, not behind it

  Scenario: It waits out of the way of the unloader at the pipe
    Given the chopper is 50 m into its row
    When the next unloader is called from 60 m beside the row
    Then its place is at least 12 m beside the chopper's way

  Scenario: Shortly before the chopper's turn, the handover point is on the next row
    Given the chopper is 260 m into its row
    When the next unloader is called from 60 m beside the row
    Then it drives to a place beside the chopper's next row, on the harvested side there

  Scenario: At the handover point it waits, and takes over at the pipe when the chopper comes level
    Given the chopper is 50 m into its row
    And the next unloader waits at its handover point
    When the unloader at the pipe is full and the chopper comes level with the next one
    Then the next one takes over at the pipe

  Scenario: If the chopper stops before the handover point, the next one comes to it
    Given the chopper is 50 m into its row
    And the next unloader waits at its handover point
    When the unloader at the pipe is full and the chopper stops 40 m before the handover point
    Then within 10 seconds the next one plans a way to the chopper
