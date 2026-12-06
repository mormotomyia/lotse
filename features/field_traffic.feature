Feature: One place on the field decides who may drive where
  Decided by the user (2026-12-06): instead of eight rules that each decide alone who gives way, one place
  (FieldTraffic) hands out the room on the field. Every frame each vehicle says where it wants to drive in the next
  seconds (as far as it needs to stop in time). The room is handed out in one order of priority:
    chopper > full unloader on its way to the silo > unloader at the pipe > called unloader > unloader going to park
  A vehicle only drives into room it got, and never into a vehicle that stands there. One that got no room waits for
  the one in its way. If one that stands is in the way of a higher one, it gets out of its way (back along its own
  track, or on forward) and waits there until that one has passed. If vehicles wait for each other in a circle, the
  one with the lowest priority in the circle gets out of the way. There is no waiting with patience and trying again.
  Measured before (v52, 300 m x 150 m, 2 choppers x 3 unloaders): eight mechanisms with two priority orders that
  contradicted each other, 355 collisions, the same unloader told 134 times in a row that it was in the way, 56 %
  of the field harvested.
  In these scenarios the vehicles drive straight lines at 3 m/s; only their movement is simulated.

  Scenario Outline: Where two want the same room, the higher priority drives first
    Given vehicle A, <first>, at 100, 50 facing east wants to drive 40 m east
    And vehicle B, <second>, at 120, 30 facing north wants to drive 40 m north
    When they drive for 30 seconds
    Then A was never held up by another vehicle
    And B waited for A
    And A has driven its 40 m
    And B has driven its 40 m
    And no two outlines ever came closer than 1 m

    Examples:
      | first                    | second                        |
      | a chopper                | a full unloader               |
      | a full unloader          | the unloader at the pipe      |
      | the unloader at the pipe | a called unloader             |
      | a called unloader        | an unloader going to park     |

  Scenario: Nobody drives into a vehicle that stands in its way
    Given vehicle A, a called unloader, at 100, 50 facing east wants to drive 40 m east
    And vehicle B, a chopper, stands at 125, 50 facing north
    When they drive for 20 seconds
    Then A waited for B
    And B did not make way
    And no two outlines ever came closer than 1 m

  Scenario: One that stands in the way of a higher priority gets out of its way and lets it pass
    Given vehicle A, a full unloader, at 100, 50 facing east wants to drive 60 m east
    And vehicle B, an unloader going to park, stands at 125, 50 facing south, having come 30 m from the north
    When they drive for 60 seconds
    Then B made way for A
    And A has driven its 60 m
    And no two outlines ever came closer than 1 m

  Scenario: Two that stand face to face: the lower priority gets out of the way
    Given vehicle A, a full unloader, at 100, 50 facing east wants to drive 40 m east
    And vehicle B, a called unloader, at 125, 50 facing west, having come 80 m from the east, wants to drive 40 m west
    When they drive for 60 seconds
    Then B made way for A
    And A did not make way
    And A has driven its 40 m
    And no two outlines ever came closer than 1 m

  Scenario: Queuing behind a moving vehicle is fine
    Given vehicle A, a called unloader, at 100, 50 facing east wants to drive 60 m east
    And vehicle B, an unloader going to park, at 80, 50 facing east wants to drive 60 m east
    When they drive for 40 seconds
    Then A was never held up by another vehicle
    And A did not make way
    And B did not make way
    And A has driven its 60 m
    And no two outlines ever came closer than 1 m

  Scenario: The work per frame stays small
    Given 20 vehicles spread over a field of 300 m by 150 m, each wanting to drive 40 m
    When the room is handed out 200 times
    Then handing out the room took less than 0.5 ms per frame on average
