Feature: Many vehicles on the user's real AutoDrive network (lesson 4: learning to drive)
  The user, 2026-12-10: "you must be able to manoeuvre 50 vehicles on such a course at once".
  The network: the user's savegame3 (Flat_Acres_4X_map), a snapshot in tests/data/savegame3_ad.xml.
  Each vehicle has a tour of markers; it drives to them in turn, waits at each, and drives on.
  The rules of following.feature (rule A) and right_of_way.feature (priorities, rule D) hold everywhere.

  The scenarios marked @decided-2026-12-10 were proposals the user accepted on 2026-12-10 ("Ja, Regeln + B").

  Background:
    Given the user's network
    And rigs (Fendt 1050 / 930, Axion 960 with Cargos 750 / 760) and choppers

  Scenario: The route is AutoDrive's, found fast
    Given a vehicle at a marker and the next marker of its tour
    When it plans its way
    Then the route costs exactly what AutoDrive's own search finds (drive time by the turn angles, subprio x 20)
    And it never takes more than one frame's share of time: the search runs in slices across frames

  Scenario: It turns round via the network, not on the spot
    Given a vehicle that arrived at a marker coming from node P
    When it plans its way on
    Then AutoDrive's turn rule (at most 80 degrees) holds at the marker too, as if it came from P

  @decided-2026-12-10
  Scenario: A corner too sharp for the vehicle is cut, as far as needed
    Given a corner of the network tighter than the vehicle can drive (its radius: turning radius + 1 m, a rig's trailer
      in a steady turn at most its joint's limit less 8 degrees: 9.1 to 11.3 m for the user's rigs)
    Then its course cuts the corner on the inside, as little as possible, at most 4 m off AutoDrive's line
    And it slows down to what the rounded corner allows (lateral acceleration 1.5 m/s^2)

  @decided-2026-12-10
  Scenario: A corner it cannot drive even when cut is avoided
    Given a corner that needs more than 4 m of cutting for the vehicle (a turnaround loop of 4 m radius)
    Then that turn is forbidden for vehicles of its radius and the route is planned again around it
    And if there is no other way, that marker is skipped (noted), the next one of its tour taken

  @decided-2026-12-10
  Scenario: A marker it cannot leave is not part of a tour
    Given a marker at a dead end that AutoDrive's turn rule allows no way out of (Feld13, Feld12, Feld 7, ...)
    Then no tour goes there (a rig cannot turn on the spot)

  @decided-2026-12-10
  Scenario: Oncoming traffic on the neighbouring lane is no one to brake for
    Given two vehicles meeting on a two-way road (the map's lanes 3.0 to 3.5 m apart)
    And the other vehicle faces against my way (within 14 degrees: not one turning, e.g. a chopper swinging its tail)
    Then it is on my way only once its outline is within my own width (rule A's 0.5 m side margin is not for it)
    And neither slows down for the other

  @decided-2026-12-10
  Scenario: A chopper folds its header on the road
    Given a chopper with a 7.5 m header
    Then on the road network it drives with the header folded (3.0 m wide)

  @decided-2026-12-10
  Scenario: Queueing at a marker
    Given a vehicle waiting at a marker (10 to 30 s)
    And another one with the same marker as its goal
    Then the second one stops behind it with rule A's gap and moves up when it leaves

  @decided-2026-12-10
  Scenario: It plans while it waits
    Given a vehicle arriving at a marker
    Then it plans its way on while it waits there, and drives on when both the waiting and the plan are done

  @decided-2026-12-10
  Scenario: In a junction area it cuts less
    Given a corner in a junction area (within 15 m of its nodes) too tight for the vehicle
    Then its course cuts it by at most 2 m (the right of way there is worked out on AutoDrive's lines)
    And it is driven if what is left is no tighter than 0.65 of the vehicle's radius (the trailer is kept off its
      joint's limit, the rig swings out a little), else it is avoided like any corner it cannot drive

  @decided-2026-12-10
  Scenario: A wide turner has the whole junction
    Given a vehicle whose course through a junction area is more than 1 m off AutoDrive's line, or turns tighter than
      its trailer allows there
    Then for it and for every other vehicle in that area the whole of both paths count as their conflict
    And rule D decides on that: it goes only when no one with priority reaches the area before it is through, and the
      others wait for it as long as it is in the area

  @decided-2026-12-10
  Scenario: No one enters a junction without a place to stop beyond it (the fix of the lock-up, the user's choice B)
    Given two junction areas so close together that a rig and rule A's gap do not fit between them
    When a vehicle wants to go through the first one
    Then it enters only if, beyond the first, there is a place to stop for its whole length + 5 m
      that is not itself inside the next junction area (or it can go through the next one too)
    And the vehicles in the silo corridor of the user's network (x 773/777, z -1263) no longer lock up

  @wanted
  Scenario: At a dead-end marker it turns round in several moves (the user, 2026-12-10: rule 5 is only the fallback)
    Given a marker it can only leave by turning on the spot
    And room round it to turn: a field next to it, or space known around the lane
    When it has done its job there
    Then it turns round in several moves forwards and backwards (the planner of lesson 1), within that room
    And only where no room is known is the marker left out (rule 5), and that is logged
