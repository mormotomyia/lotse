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

  # Measured (300 x 150 m field, 2 choppers, 6 unloaders): at a corner the unloader came to stand level with its
  # place, but 16 m out to the side. The pipe reaches 4 to 12.5 m to the side, so the chopper waited for it, and the
  # unloader waited too, because along the chopper it was in its place. Both stood until the end.
  Scenario: Out of pipe reach to the side while the chopper waits: the unloader closes in
    Given the chopper has stopped because its unloader is out of reach of the pipe
    And the unloader stands level with its place, but 16 m to the side of the chopper
    When the unloader drives for 30 s
    Then within 15 s it is within reach of the pipe
    And until then the chopper does not move
    And the unloader drives at most 8 km/h
    And it never comes closer to the chopper than the pipe reaches

  # Measured (v54, 300 x 150 m, 2 choppers, 6 unloaders): the unloader stood beside the chopper, but 8 m ahead of its
  # place, out of the pipe's reach. The chopper waited for it, the unloader waited for the chopper to drive (it never
  # reversed on its own). Both stood for 50 minutes.
  Scenario: Ahead of its place while the chopper waits: the unloader backs up to it
    Given the chopper has stopped because its unloader is out of reach of the pipe
    And the unloader stands beside the chopper, but 9 m ahead of its place
    When the unloader drives for 30 s
    Then within 15 s it is within reach of the pipe
    And until then the chopper does not move
    And the unloader drives at most 8 km/h

  Scenario: Chopper is standing still: steering does not move the unloader
    Given the chopper is standing still
    When the chopper steers sharply to the right
    Then the unloader drives beside the chopper

  # Beside or behind (decided by the user, 2026-12-05): the chopper sets the distance. Where the chopper may drive
  # this close (to the field edge, to the crop, to anything else), its unloader may drive beside it, as long as the
  # ground there is harvested and no other vehicle drives there or will drive there. No switching between behind
  # and beside without a reason: every change of mode has a named reason, and it is written to an event log.
  # The distance between two choppers is the one rule; the rules for their unloaders follow from it and are never
  # stricter than what two choppers keeping their distance give (decided by the user; e.g. if two choppers may be
  # 50 m apart, a rule for their unloaders must not ask for more, or the rear one keeps trying to fix it).
  # Seen before: an unloader on the headland beside its chopper swung between beside and behind (a snake line). Not
  # measured yet why. To check with the event log: in the code the choppers on neighbouring rings keep ringGap
  # (HarvestOperation) along the course, while FieldCoordinator.contestedSides blocks a side for the unloader with
  # another chopper within contestLateral across and contestAlong along, and contestAlong > ringGap.
  @pending
  Scenario: Beside the chopper wherever the chopper may drive that close
    Given the chopper drives along the headland 5 m from the field edge
    And the ground beside it towards the edge is harvested
    And no other vehicle drives there
    Then the unloader drives beside the chopper the whole time
    And it never swings between beside and behind

  @pending
  Scenario: Two choppers keeping their distance never block each other's unloader
    Given two choppers on neighbouring headland rings, the inner one at the smallest allowed gap behind the outer one
    And their unloaders drive beside them on the harvested side
    When the gap between the choppers changes between the smallest allowed gap and 20 m more
    Then no unloader ever changes between beside and behind

  @pending
  Scenario: Every change between behind and beside has a reason in the event log
    Given the chopper drives along a row and turns at its end
    When the unloader changes from beside to behind and back
    Then the event log has an entry for every change, with the time, the unloader, the old and the new mode
    And every entry names the reason: the side is not harvested, another vehicle drives there, the chopper turns or the chopper steers towards it

  # Making way (decided by the user, 2026-12-05): the unloader beside its chopper that is in the way of another
  # team's unloader coming up behind it in the same lane moves in behind its own chopper (the chopper's lane is free
  # behind it), so the other one gets through; it moves out beside again once the other one has passed. The reason
  # is in the event log. Seen: A5 beside H2 in H1's lane, A1 coming up behind to H1: 0.5 m between them.
  # Unit-backed: TestHarvestOperation.testBesideItsChopperItMakesWayForAnotherTeamsUnloaderComingUpBehind
  @pending
  Scenario: Beside its chopper it makes way for another team's unloader
    Given two choppers in neighbouring rows, the second one's unloader beside it in the first one's lane
    And the first chopper's unloader comes up behind it in that lane
    Then the second chopper's unloader moves in behind its own chopper
    And the event log names the other unloader as the reason
    And the two unloaders never come closer than 5 m
