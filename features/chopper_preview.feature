Feature: The chopper tells the unloader what is coming in the next metres
  The chopper does not just look 5 m ahead, but at least as far as chopper and unloader are long one behind
  the other, and at least 5 s of driving time. If something changes there, the unloader learns about it
  beforehand, not only when it happens.

  Background:
    Given a chopper drives straight ahead at 10 km/h
    And the left side of the chopper is already harvested
    And the unloader drives on the left of the chopper

  @pending
  Scenario: Headland coming up: the unloader knows beforehand
    When the headland begins in 15 m
    Then the unloader knows that the headland begins in 15 m
    And it already gives more room now

  @pending
  Scenario: The free side ends: move behind in time
    When there is standing crop on the left again in 15 m
    Then the unloader already moves behind the chopper now
    And it is behind before the standing crop begins

  @pending
  Scenario: The side changes: around the back to the other side
    When in 20 m there is standing crop on the left and the right is harvested
    Then the unloader moves behind the chopper to the right side
    And it does not go around in front of the chopper

  @pending
  Scenario: A bend is coming: the unloader prepares for it beforehand
    When the course turns left in 15 m
    Then the unloader already moves aside before the bend

  @pending
  Scenario: The end of the field section is coming: the chopper does not drive any further
    When the chopper reaches the end in 10 m and does not continue there
    Then the unloader does not drive out past the end

  @pending
  Scenario: The look-ahead covers at least the whole team
    Given the chopper is 9 m long
    And the unloader with its trailer is 16 m long
    Then the chopper looks at least 30 m ahead

  @pending
  Scenario: Driving fast: the look-ahead covers at least 5 seconds
    Given the chopper drives at 30 km/h to the next field section
    Then the chopper looks at least 42 m ahead

  @pending
  Scenario: Nothing changes: nothing is recalculated
    When nothing changes in the next 15 m
    Then the unloader receives no new message
