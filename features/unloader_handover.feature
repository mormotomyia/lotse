Feature: Unloaders coordinate at the chopper
  The unloaders talk to each other instead of waiting blindly: the next one is chosen by its arrival time
  and called so early that it is there when the current one is full.

  Background:
    Given an unloader holds 40000 litres
    And the chopper fills 100 litres per second

  Scenario: The fastest one comes, not the first in the list
    Given these unloaders:
      | Name | Fill (%) | Travel time (s) |
      | A    | 0        | 100             |
      | B    | 0        | 20              |
    When the unloaders are assigned
    Then B escorts the chopper
    And A waits

  Scenario: A loaded unloader is not sent, even if it is closer
    Given these unloaders:
      | Name | Fill (%) | Travel time (s) |
      | A    | 50       | 5               |
      | B    | 0        | 60              |
    When the unloaders are assigned
    Then B escorts the chopper

  Scenario: Only one replacement is called
    Given A is already escorting the chopper
    And B is empty and needs 60 seconds to reach the chopper
    And C is empty and needs 61 seconds to reach the chopper
    When A is 90 percent full
    Then B drives to the chopper
    And C waits

  Scenario: Handover without a gap
    Given A is already escorting the chopper
    And B is already waiting behind the chopper
    When A is full
    Then A drives off to unload
    And B escorts the chopper
    And the chopper does not have to stop

  Scenario: The chopper only stops if really nobody can take over
    Given A is already escorting the chopper
    When A is full
    Then A drives off to unload
    And the chopper has to stop

  Scenario: An unloader that has unloaded is back in turn
    Given A is already escorting the chopper
    And A is full and drives off to unload
    When A is empty again
    Then A escorts the chopper
    And the chopper does not have to stop

  Scenario: Call the second unloader at the configured fill level at the latest
    Given the second unloader is called at 50 percent at the latest
    And A is already escorting the chopper
    And B is empty and needs 20 seconds to reach the chopper
    When A is 49 percent full
    Then B is still waiting
    When A is 50 percent full
    Then B drives to the chopper

  Scenario: The call is based on the measured throughput, not on a fixed value
    Given A is already escorting the chopper
    And B is empty and needs 60 seconds to reach the chopper
    And over the last 20 seconds the chopper has harvested 200 litres per second
    Then B is called earlier than at 100 litres per second

  # Decided by the user: how long A lasts at the measured rate against B's way and settling in, with a 20 % buffer
  Scenario: B is called when A lasts no longer than its way with a 20 percent buffer
    Given A is already escorting the chopper
    And B is empty and needs 60 seconds to reach the chopper
    And B needs 10 seconds to catch up and get into position
    When A is 75 percent full
    Then B is still waiting
    When A is 80 percent full
    Then B drives to the chopper
    # 40000 l, 100 l/s measured. B needs 1.2 * (60 s + 10 s) = 84 s.
    # at 75 %: 25 % * 40000 l / 100 l/s = 100 s, that is still enough
    # at 80 %: 20 % * 40000 l / 100 l/s = 80 s, now B has to go

  @pending
  Scenario: Whoever is not needed waits at the field edge, not just anywhere
    Given A is already escorting the chopper
    And B is empty and has not been called yet
    Then B waits at the field edge on the headland

  Scenario: At 0 percent both unloaders always drive along
    Given the second unloader is called at 0 percent
    And A is already escorting the chopper
    And B is empty and needs 20 seconds to reach the chopper
    Then B drives to the chopper
    And B then waits behind the chopper until A is full

  Scenario: Handover as soon as the new one is within reach of the pipe
    Given A is already escorting the chopper
    And B is already waiting behind the chopper
    When A is full
    Then B escorts the chopper
    And B moves to the position at the pipe
    And the chopper drives on

  Scenario: No second unloader: slow down gently from 98 percent
    Given A is already escorting the chopper
    And there is no second unloader
    When A is 97 percent full
    Then the chopper drives at full speed
    When A is 99 percent full
    Then the chopper slows down
    When A is full
    Then the chopper stops

  Scenario: The second one comes too late: slow down gently and wait for it
    Given A is already escorting the chopper
    And B is empty and needs 60 seconds to reach the chopper
    When A is full
    Then the chopper stops
    When B is within reach of the pipe
    Then the chopper drives on

  @pending
  Scenario: The arrival time comes from the real route, not from the straight-line distance
    Given B is closer as the crow flies but has to drive around the field
    Then B is scheduled by its travel time
