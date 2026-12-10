Feature: Plan a way and stand where the goal says
  The user draws obstacles, a start, a goal (each with a heading) and waypoints. The planner finds a drivable
  way; the driver drives it. Asked for by the user on 2026-12-08 after a planned run ended skewed and snaked.
  Tests: in brackets on each scenario (tests/test_planner.lua; tests/test_features.lua checks they exist).

  Scenario: The rig ends on the goal, trailer straight behind  [TestPlanner.testTheRigStandsOnTheGoalStraight]
    Given the rig at (0, 0) facing north in the open
    And the goal at (25, 60) facing north
    When the way is planned and the rig drives it
    Then the tractor stands at most 0.3 m from the goal
    And the tractor faces the goal's heading within 2 degrees
    And the trailer faces the goal's heading within 3 degrees

  Scenario: The user's run: round a block, through a waypoint, onto the goal  [TestPlanner.testTheUsersRun]
    Given the rig at (-35.5, -49.4) facing 15 degrees right of north
    And a block from (-16.2, -17.6) to (-3.8, 21.1) with a gap of 1 m
    And a waypoint at (13.5, -18.9)
    And the goal at (19, 29.9) facing north
    When the way is planned and the rig drives it
    Then it passes the waypoint within 2 m
    And it does not touch the block
    And the tractor stands at most 0.3 m from the goal, facing its heading within 2 degrees
    And the trailer faces the goal's heading within 3 degrees
    And the way does not snake: it changes from a left to a right bend at most 3 times

  Scenario: In the open the way is the shortest one with the rig's turning circle  [TestPlanner.testNoDetoursInTheOpen]
    Given the rig at (0, 0) facing north in the open
    And a waypoint at (30, 40)
    And the goal at (30, 90) facing north
    When the way is planned
    Then it changes from a left to a right bend at most 2 times
    And it is at most 10 % longer than the straight lines start - waypoint - goal plus 10 m
