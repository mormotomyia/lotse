Feature: The unloader's rig has a trailer
  Tractor and trailer are connected by the drawbar. The articulation angle between them has a maximum.
  Reversing is allowed, up to 10 km/h, but only as much as necessary.

  @pending
  Scenario: The articulation angle stays below the maximum
    Given a rig with a maximum articulation angle of 60 degrees
    When the unloader turns within a land
    Then the articulation angle always stays below 60 degrees

  @pending
  Scenario: Forwards is enough: no reversing
    Given there is enough room on the headland to turn forwards
    When the unloader turns
    Then it does not reverse

  @pending
  Scenario: Reverse only when necessary, and at most 10 km/h
    Given there is not enough room on the headland to turn forwards
    When the unloader turns
    Then it reverses at no more than 10 km/h
    And it reverses as little as possible

  @pending
  Scenario: The trailer stays within reach of the pipe
    Given the unloader drives beside the chopper
    Then the trailer, not the tractor, is within reach of the pipe
