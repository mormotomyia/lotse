Feature: The demo run keeps every agreed rule
  The demo the user watches (decided 2026-12-05): a field of 300 m by 150 m, 2 choppers with 3 unloaders each, the
  silo 2000 m away, road, strip and car park as in field_logistics.feature. One simulated run of up to 60 minutes
  with the same mod code as in the game; every scenario checks one agreed rule on it, so a broken demo makes these
  scenarios fail instead of showing up only in the animation.

  Background:
    Given the demo: a field of 300 m by 150 m, 2 choppers with 3 unloaders each
    When the demo has run for up to 60 minutes

  Scenario: The field is harvested completely
    Then every chopper has finished its part of the field

  Scenario: The chopper never harvests without an unloader at its pipe
    Then no chopper harvested more than 2 m without an unloader within reach of its pipe

  Scenario: No unloader drives through standing crop
    Then no unloader was in standing crop for more than 2 seconds

  Scenario: Unloaders keep their distance on the field
    Then on the field no two unloaders came closer than 5 m, except the two taking turns at one chopper

  Scenario: On the road unloaders keep their distance on their lane
    Then on the road no two unloaders on the same lane came closer than 15 m

  Scenario: Nobody stands on the road
    Then no unloader stood still on the road

  Scenario: Nobody drives against the direction of a lane
    Then no unloader drove against the direction of a lane

  Scenario: Off the field only on the road and the car park
    Then no unloader drove beside the road, the field and the car park

  Scenario: No way round the field
    Then no unloader drove more than half way round the field in one go

  Scenario: Unloaders that are not called wait in their bay
    Then every unloader that was not called waited only in its own bay

  Scenario: Nobody stays stuck
    # decided by the user (2026-12-06): one place hands out the room (FieldTraffic); of vehicles that stand for each
    # other the lower priority gets out of the way, so nobody stands for another one for long
    Then no vehicle stood for another one for more than 30 seconds in a row

  # Decided by the user (2026-12-07): the place a chopper calls its unloader to must not go stale. Measured (v60):
  # the unloader drove to where the chopper was when it called, the chopper drove on, and the unloader went back
  # over the road to where it was needed then, 17 times in 33 minutes.
  Scenario: A called unloader does not go back onto the road on its way to its chopper
    Then no called unloader drove from the field back onto the road

  # Measured (v60): unloaders on their way stood still on the road and on the field for 35 to 70 seconds
  Scenario: Unloaders on their way do not stand around
    Then no unloader on its way stood still for more than 20 seconds in a row

  # Decided by the user (2026-12-07): every unloader pulls a trailer (tests/sim/Trailer.lua); the pipe fills the
  # trailer. Reversing a trailer is hard: it is allowed, at most 10 km/h, only as much as necessary.
  Scenario: No rig jackknifes
    Then no rig's trailer turned more than 60 degrees against its tractor

  @proposal
  Scenario: Unloaders reverse only a little
    Then no unloader reversed more than 15 m in one go

  Scenario: No two vehicles touch
    Then no two vehicles touched each other

  Scenario: A chopper does not stand while its unloader is at its pipe
    # measured (v52): the unloader at the pipe switched to planning a way for a moment, the chopper counted that as
    # "no unloader" and stood although the unloader was 8.5 m beside it
    Then no chopper stood for more than 5 seconds while its unloader was within reach of its pipe

  @proposal
  Scenario: The choppers stand only a small part of the time
    Then no chopper stood for more than 15 percent of its time on the field
