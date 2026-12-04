Feature: The unloader escorts the chopper
  The unloader drives beside the pipe and makes room for the chopper, the way a human driver would.
  Steering strengths: "very slightly" 0.01 rad/s, "slightly" 0.02 rad/s, "noticeably" 0.06 rad/s, "sharply" 0.4 rad/s.

  Background:
    Given a chopper drives straight ahead at 10 km/h
    And the pipe points to the right
    And the unloader drives beside the pipe

  Scenario: Driving alongside the pipe
    Then the unloader drives beside the chopper
    And it drives 7 m to the side of the chopper
    And it drives as fast as the chopper

  Scenario: Even very slight steering towards the unloader makes room
    When the chopper steers very slightly to the right
    Then the unloader moves aside
    And it drives at least 8.5 m to the side of the chopper

  Scenario: The harder the chopper steers towards the unloader, the more room
    When the chopper steers slightly to the right
    And then it steers noticeably to the right
    Then the distance when steering noticeably is greater than when steering slightly

  Scenario: Steering away from the unloader changes nothing
    When the chopper steers noticeably to the left
    Then the unloader drives beside the chopper
    And it drives 7 m to the side of the chopper

  Scenario: Sharp steering towards the unloader: drop back
    When the chopper steers sharply to the right
    Then the unloader drops back behind the chopper
    And it drives at least 12 m behind the chopper

  Scenario: Give more room before the headland
    When the headland is still 20 m away
    Then the unloader gives more room before the headland
    And it drives at least 9.5 m to the side of the chopper
    And it drives at least 6 m behind the chopper

  Scenario: Headland still far away
    When the headland is still 40 m away
    Then the unloader drives beside the chopper

  Scenario: Turning away from the unloader: wait diagonally behind
    When the chopper turns left at the headland
    Then the unloader waits diagonally behind the chopper
    And it drives at least 12 m behind the chopper

  Scenario: Turning towards the unloader: wait directly behind
    When the chopper turns right at the headland
    Then the unloader waits directly behind the chopper
    And it drives at least 12 m behind the chopper

  Scenario: Without a free side the unloader drives in the chopper's track
    Given the chopper has driven along a row and turns 180 degrees
    And no side has been harvested yet
    Then the unloader's target lies on the track the chopper has driven

  Scenario: After the turn first to the side, then forwards
    Given the unloader stands 12 m directly behind the chopper
    When the chopper drives straight ahead again
    Then the unloader first moves to the side
    And it does not move any further forwards

  Scenario: Opening cut: no free side yet
    Given no side has been harvested yet
    Then the unloader follows behind the chopper

  Scenario: Far behind: catch up across the field at up to 40 km/h
    Given the unloader is 50 m too far behind
    Then it drives at 40 km/h

  Scenario: Never faster than 40 km/h on the field
    Given the unloader is 200 m too far behind
    Then it drives at most 40 km/h

  # The unloader does not run away from its chopper: fast only on the way towards it.
  Scenario: Driving away from the chopper: no catch-up speed
    Given the unloader is 30 m too far behind
    But it faces away from the chopper
    Then it drives at most 10 km/h

  Scenario: Facing the chopper: catch up fast
    Given the unloader is 30 m too far behind
    And it faces the chopper
    Then it drives faster than 20 km/h

  Scenario: More than 50 m away: never further away fast
    Given the unloader is 60 m to the side of the chopper
    And it drives slightly away from the chopper
    Then it drives at most 10 km/h

  Scenario: Shortly before the target, brake to chopper speed in time
    Given the unloader is 3 m too far behind
    Then it drives faster than the chopper
    But at most so fast that it can still brake to chopper speed before reaching the target

  Scenario: Fast chopper at 20 km/h: the unloader keeps up
    Given the chopper drives at 20 km/h
    And the unloader is 20 m too far behind
    Then it drives faster than the chopper

  Scenario: Too far ahead: slow down, but never reverse
    Given the unloader is 50 m too far ahead
    Then it stops and does not reverse

  Scenario: Chopper is standing still: steering does not move the unloader
    Given the chopper is standing still
    When the chopper steers sharply to the right
    Then the unloader drives beside the chopper
