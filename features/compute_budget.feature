Feature: Path planning costs no FPS and nobody waits for it
  Today a Courseplay vehicle stands still while it computes, and may use up to 20 ms per frame for it.
  AutoDrive only ever lets one vehicle compute at a time.

  @pending
  Scenario: All vehicles together compute at most 3 ms per frame
    Given 4 vehicles need a new path at the same time
    Then all 4 together compute at most 3 ms per frame

  @pending
  Scenario: The most urgent vehicle computes first
    Given the chopper needs a new unloader in 10 seconds
    And another vehicle is driving to the farm
    Then the unloader for the chopper gets computing time first

  @pending
  Scenario: Set off while the path is still being improved
    Given an unloader needs a path to the chopper
    Then it sets off immediately on a provisional path
    And the path is improved while driving

  @pending
  Scenario: Identical paths are not computed twice
    Given two unloaders drive the same route to the silo
    Then the path is computed only once
