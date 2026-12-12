Feature: Many vehicles on the user's real AutoDrive network (lesson 4: learning to drive)
  The user, 2026-12-10: "you must be able to manoeuvre 50 vehicles on such a course at once".
  The network: the user's savegame3 (Flat_Acres_4X_map), a snapshot in tests/data/savegame3_ad.xml.
  Each vehicle has a tour of markers; it drives to them in turn, waits at each, and drives on.
  The rules of following.feature (rule A) and right_of_way.feature (priorities, rule D) hold everywhere.

  The scenarios marked @decided-2026-12-10 were proposals the user accepted on 2026-12-10 ("Ja, Regeln + B"), the
  lock-up fix's four details and the waiting-time priority included.
  Scenarios marked @proposed-2026-12-12 are details of rule A at junctions found in the 50-vehicle run, for the user
  to decide.
  Scenarios marked @wanted are asked for and not built yet. Each scenario names its tests in brackets
  (tests/test_features.lua checks they exist).

  Background:
    Given the user's network
    And rigs (Fendt 1050 / 930, Axion 960 with Cargos 750 / 760) and choppers

  Scenario: The route is AutoDrive's, found fast  [TestRealRoutes.testTheFastSearchFindsRoutesAsCheapAsAutoDrivesOwn, TestNetworkRoute.testSubPrioRoadsCost20Times, TestRealRoutes.testTheSearchCanRunInTimeSlices, TestRealRoutes.testTheFastSearchFindsTheRoutesAcrossTheMap, TestTours.testRoutesArePlannedInTimeSlices]
    Given a vehicle at a marker and the next marker of its tour
    When it plans its way
    Then the route costs exactly what AutoDrive's own search finds (drive time by the turn angles, subprio x 20)
    And it never takes more than one frame's share of time: the search runs in slices across frames (how fast: the
      benchmark tests/bench_real_network.lua)

  Scenario: It turns round via the network, not on the spot  [TestRealRoutes.testTheTurnRuleHoldsAtTheStartWhenItIsKnownWhereItCameFrom, TestNetworkRoute.testNoTurnSharperThan80DegAtANode]
    Given a vehicle that arrived at a marker coming from node P
    When it plans its way on
    Then AutoDrive's turn rule (at most 80 degrees) holds at the marker too, as if it came from P

  @decided-2026-12-10
  Scenario: A corner too sharp for the vehicle is cut, as far as needed  [TestRouteCourse.testTheRadiusEachVehicleNeeds, TestRouteCourse.testASharpCornerIsRoundedToTheRadiusTheVehicleNeeds, TestRouteCourse.testEveryRigDrivesTheRoundedCorner, TestRouteCourse.testACornerAtTheStartIsRoundedWithTheWayItCameAlong, TestDriver.testItSlowsDownForCurvesAndForTheEnd]
    Given a corner of the network tighter than the vehicle can drive (its radius: turning radius + 1 m, a rig's trailer
      in a steady turn at most its joint's limit less 8 degrees: 9.1 to 11.3 m for the user's rigs)
    Then its course cuts the corner on the inside, as little as possible, at most 4 m off AutoDrive's line
    And it slows down to what the rounded corner allows (lateral acceleration 1.5 m/s^2)

  @decided-2026-12-10
  Scenario: A corner it cannot drive even when cut is avoided  [TestRouteCourse.testACornerTooSharpToRoundWithinTheCutIsReported, TestRealRoutes.testAForbiddenTurnIsAvoided, TestTours.testAnUndrivableCornerIsNeverDriven, TestTours.testAMarkerItCannotReachIsSkipped]
    Given a corner that needs more than 4 m of cutting for the vehicle (a turnaround loop of 4 m radius)
    Then that turn is forbidden for vehicles of its radius and the route is planned again around it
    And if there is no other way, that marker is skipped (noted), the next one of its tour taken

  @decided-2026-12-10
  Scenario: A marker it cannot leave is not part of a tour  [TestToursAtMarkers.testAtADeadEndMarkerARigFindsNoWayOn, TestToursAtMarkers.testEveryMarkerOfATourCanBeLeftOnToTheNext]
    Given a marker at a dead end that AutoDrive's turn rule allows no way out of (Feld13, Feld12, Feld 7, ...)
    Then no tour goes there (a rig cannot turn on the spot)

  @decided-2026-12-10
  Scenario: Oncoming traffic on the neighbouring lane is no one to brake for  [TestFollowing.testAnOncomingVehicleOnTheNeighbouringLaneIsNoOneToBrakeFor, TestFollowing.testAnOncomingVehicleInMyOwnWidthIsOnMyWay]
    Given two vehicles meeting on a two-way road (the map's lanes 3.0 to 3.5 m apart)
    And the other vehicle faces against my way (within 14 degrees: not one turning, e.g. a chopper swinging its tail)
    Then it is on my way only once its outline is within my own width (rule A's 0.5 m side margin is not for it)
    And neither slows down for the other

  @decided-2026-12-10
  Scenario: A chopper folds its header on the road  [TestChopperOnTheRoad, TestRealScenarios.testTheScenarioFiles]
    Given a chopper with a 7.5 m header
    Then on the road network it drives with the header folded to 3.0 m, no wider than the chopper itself (3.3 m)

  @decided-2026-12-10
  Scenario: Queueing at a marker  [TestToursAtMarkers.testTheSecondOneQueuesBehindTheOneWaitingAtItsMarker]
    Given a vehicle waiting at a marker (10 to 30 s)
    And another one with the same marker as its goal
    Then the second one stops behind it with rule A's gap and moves up when it leaves

  @decided-2026-12-10
  Scenario: It plans while it waits  [TestToursAtMarkers.testItPlansItsWayOnWhileItWaits, TestToursAtMarkers.testItDrivesOnWhenBothTheWaitingAndThePlanAreDone, TestTours.testOnArrivalItWaitsAndDrivesOnToItsNextMarker]
    Given a vehicle arriving at a marker
    Then it plans its way on while it waits there, and drives on when both the waiting and the plan are done

  @decided-2026-12-10
  Scenario: In a junction area it cuts less  [TestRouteCourse.testInAJunctionItCutsLess]
    Given a corner in a junction area (within 15 m of its nodes) too tight for the vehicle
    Then its course cuts it by at most 2 m (the right of way there is worked out on AutoDrive's lines)
    And it is driven if what is left is no tighter than 0.65 of the vehicle's radius (the trailer is kept off its
      joint's limit, the rig swings out a little), else it is avoided like any corner it cannot drive

  @decided-2026-12-10
  Scenario: A wide turner has the whole junction  [TestWideTurners.testARigOffAutoDrivesLineInAJunctionIsWide]
    Given a vehicle whose course through a junction area is more than 1 m off AutoDrive's line, or turns tighter than
      its trailer allows there
    Then for it and for every other vehicle in that area the whole of both paths count as their conflict
    And rule D decides on that: it goes only when no one with priority reaches the area before it is through, and the
      others wait for it as long as it is in the area

  # testFiftyVehiclesDoNotLockUp is still red (2026-12-12): no circle of waits at junctions any more, but in the busy
  # silo corridor single vehicles wait up to ~3 min (area 37 is the bottleneck; notes/real-network-status.md)
  @decided-2026-12-10
  Scenario: No one enters a junction without a place to stop beyond it (the fix of the lock-up, the user's choice B)  [TestJunctionChain, TestJunctionSafePoint, TestRealScenarios.testTheSiloCorridorDoesNotLockUp, TestRealScenarios.testFiftyVehiclesDoNotLockUp]
    Given two junction areas so close together that a rig and rule A's gap do not fit between them
    When a vehicle wants to go through the first one
    Then it enters only if, beyond the first, there is a place to stop for its whole length + 5 m
      that is not itself inside the next junction area (or it can go through the next one too)
    And the vehicles in the silo corridor of the user's network (x 773/777, z -1263) no longer lock up

  @decided-2026-12-10
  Scenario: Through chained junction areas it goes as one  [TestJunctionChain.testWhenBothAreFreeItIsCommittedToBoth, TestJunctionChain.testOneGoingThroughTheChainCountsAtTheSecond]
    Given a vehicle that went into a junction area chained to the next one (no place to stop between them)
    Then it is committed to the next one too: that area's stop line is no place for it to wait
    And for the others in the next area it counts as committed there, unless it stands behind another one

  @decided-2026-12-10
  Scenario: One stuck behind me is no reason to wait  [TestJunctionHeldUp.testOneFollowingMeIsNoReasonToWait]
    Given a vehicle at its stop line and another one with priority whose way is blocked by me, or by a queue behind me,
      or by one in that queue waiting for me (on the user's map a route passes an area twice, its second line inside
      the area; and a marker right at a merge)
    Then that other one cannot come before me: I do not wait for it

  @decided-2026-12-10
  Scenario: Starting inside a junction area or past a stop line, it waits where it stands  [TestJunctionStartInside]
    Given a vehicle that starts at a marker inside a junction area (Feld 6), or between an approach's stop line and the area
    Then rule D holds for it as at a stop line where its front is: it pulls out only when the area is free for it

  @decided-2026-12-10
  Scenario: The place to stop is only free of whoever will not stand there  [TestJunctionSafePoint.testOneClosingUpOnAStandingOneLeavesNoRoom, TestJunctionSafePoint.testOneDrivingOnLeavesRoom]
    Given the place to stop beyond a junction area
    Then one standing there, waiting or held up at its own line, closing up on one standing, or coming up to a line it
      is not yet free to pass, takes the place; one driving on does not
    And where its own course ends before (at its marker), the place is up to that end

  # (the user decided the rule 2026-12-10; the details below are the lab's way to make it work, for review)
  @decided-2026-12-10
  Scenario: Whoever has waited long gets priority  [TestJunctionLongWait, TestRealScenarios.testFiftyVehiclesDoNotLockUp]
    Given a vehicle that has waited at its stop line longer than 60 s (a setting)
    Then every vehicle that has not entered the area yet yields to it as if it had the higher rank: it stops at its
      own line and waits until the long waiter has gone, even if it would be through before (unless it cannot stop
      before its line any more)
    And one on a road with priority (no stop line) stops where its line would be; one in a ring never yields
    And of several that have waited long, the one waiting longest goes first; one that waits for room beyond the area
      has no priority over another long waiter (one standing in its place may wait for that one)
    And whoever is inside already keeps going (committed, going, in the ring): only new entries yield
    And rule D still holds for the long waiter: it goes only when no one inside or with priority reaches its conflict
      point before it is through, and there is room for it beyond the area
    And through chained areas its priority holds at the next one too

  Scenario: The next stop line is checked in time  [TestJunctionChain.testTheNextLineIsCheckedWhileItIsStillInTheAreaBefore, TestJunctionHeldUp.testARoutesLaterPassageThroughTheSameAreaCounts]
    Given a vehicle still in a junction area it is committed to, with a place to stop before the next area
    Then the next area's stop line is checked already, not only once its rear has left the first area
    And a route through the same area twice counts there with its later passage too

  @proposed-2026-12-12
  Scenario: One standing where it started is passed only with rule A's gap in front of it  [TestJunctionStartInside.testOneComingThroughTheFrontGapOfOneStandingWhereItStartedWaitsForIt, TestJunctionStartInside.testOneStandingAtItsLineIsNoReasonToWait]
    Given a vehicle standing at a marker inside a junction area or past its stop line (its line where its front is)
    And another lane passing nearer to its front than rule A's 5 m (the user's map: G 14 at (782, 1135), 0.9 m)
    When a vehicle comes along that lane to the area
    Then it waits at its own stop line for the one standing there, as for one inside the area, and the one standing
      goes first
    And one standing at an ordinary stop line (5 m clear of the others' lanes) is still no reason to wait

  @proposed-2026-12-12
  Scenario: The stop line on the vehicle's own course  [TestJunctionOwnLine]
    Given a vehicle whose course leaves AutoDrive's line before a junction area (a corner rounded where it starts
      beside a marker, a corner cut)
    When its corridor on that course comes nearer to another lane than the area's stop line allows (rule A's 5 m from
      its front, another's body 1.65 m each side of its lane; the user's map: G 27 at (1394, -1508), 4.1 m)
    Then its stop line is moved back until rule A's gap fits (at most 15 m)

  @wanted
  Scenario: At a dead-end marker it turns round in several moves (the user, 2026-12-10: rule 5 is only the fallback)  [wanted]
    Given a marker it can only leave by turning on the spot
    And room round it to turn: a field next to it, or space known around the lane
    When it has done its job there
    Then it turns round in several moves forwards and backwards (the planner of lesson 1), within that room
    And only where no room is known is the marker left out (rule 5: "A marker it cannot leave is not part of a
      tour"), and that is logged
