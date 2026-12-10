Feature: Right of way on the road network (lesson 3)
  Vehicles drive routes over AutoDrive's road network (decided by the user 2026-12-08: exactly AutoDrive's network).
  A way used by more than one vehicle is a shared way; its rules belong to the network, not to a vehicle.
  Junction areas: the merges, splits and lanes that cross near each other are one area. AutoDrive has no stop lines;
  the lab puts them before the junction area (decided 2026-12-10 after the comparison the user asked for: stop lines
  before every merge, inside a crossing, locked up or broke rule A in 3 of 4 cases; tests/test_right_of_way.lua,
  notes/right-of-way-status.md). A stop line lies clear of every other lane through the area and of the trailers
  cutting its corners; a lane that outranks all others in its area has none.

  Priority, decided by the user 2026-12-08 (1 - 3) and 2026-12-10 (4):
    1. A roundabout: whoever is in the ring goes first (a ring: a closed one-way loop in the network).
    2. Road before yard path: lanes of the game's traffic system (AutoDrive flag 2) go before recorded paths.
    3. Equal rank: right before left.
    4. A left-turner yields to oncoming traffic; when both turn left, the first to arrive goes.
  Rule D, "free to the safe point" (the user's idea, instead of reserving time windows):
    At its stop line a vehicle asks: is my way free up to the point where I am out of the danger zone?
    - no one with priority reaches my conflict point before I am through it, with rule A's gap;
    - at that safe point there is room for my whole length + 5 m (no entering a full roundabout or junction).
    If yes, it goes. Nothing is reserved: several can go at once when their ways do not meet in time.
    Whoever waits at its own stop line (held up itself) is no reason for anyone to wait.
  Rule A (5 m + reaction + braking distance, along the own way) holds for everyone at every moment.

  Scenario: Eight vehicles in the roundabout, all starting at once  [TestRightOfWayScenarios.testEightInTheRoundaboutAllStartingAtOnce]
    Given the roundabout network, two vehicles on every arm, each to the 2nd or 3rd exit
    When all start at once
    Then all of them leave at their exit and arrive
    And no vehicle in the ring ever brakes for one entering
    And rule A holds for everyone, no one touches anyone

  Scenario: The ring goes first, even if the one entering would be there first  [TestRightOfWayScenarios.testTheRingGoesFirstEvenIfTheOneEnteringWouldBeThereFirst, TestRightOfWayNetwork.testTheRingGoesFirst]
    Given one vehicle in the ring and one at the entry that would reach the merge a little earlier
    Then the one at the entry waits at its stop line and goes in behind the one in the ring

  Scenario: Two whose ways do not meet in time go at once  [TestRightOfWayScenarios.testTwoWhoseWaysDoNotMeetInTimeGoAtOnce, TestJunctionTimeCheck]
    Given one entering to go straight on and the one opposite entering to the 3rd exit
    When both reach their stop lines together
    Then both go without waiting for each other

  Scenario: No entering a full roundabout  [TestRightOfWayScenarios.testNoEnteringAFullRoundabout, TestJunctionSafePoint]
    Given the exit of a vehicle blocked by a vehicle standing just behind the exit
    Then it waits at its entry's stop line instead of entering and standing in the ring

  Scenario: Whoever waits itself is no reason to wait  [TestRightOfWayScenarios.testWhoeverWaitsItselfIsNoReasonToWait, TestJunctionHeldUp]
    Given a vehicle at a stop line held up by another one
    Then no one with lower or equal priority waits for it

  Scenario: Road before yard path  [TestRightOfWayScenarios.testRoadBeforeYardPath, TestRightOfWayNetwork.testARoadGoesBeforeAYardPath]
    Given a vehicle coming out of a yard path (recorded, no traffic-system flag) onto a traffic-system road
    And one coming along the road
    Then the one from the yard path waits until the road is free to its safe point

  Scenario: Right before left at equal roads  [TestRightOfWayScenarios.testRightBeforeLeftAtEqualRoads, TestRightOfWayNetwork.testRightBeforeLeftAtEqualRoads, TestJunctionPriority]
    Given two vehicles reaching a crossing of equal roads at the same time, one coming from the other's right
    Then the one from the right goes first

  Scenario: A left-turner yields to oncoming traffic  [TestRightOfWayNetwork.testALeftTurnerYieldsToOncomingTraffic, TestRightOfWayNetwork.testOpposingLeftTurnersPassEachOtherAndCrossingWaysConflict, TestRightOfWayComparison.testFourAQueueOfLeftTurnersOnlyBeforeTheAreaWorks, TestRightOfWayComparison.testOneTwoOpposingLeftTurnersPassEachOtherInBoth]
    Given two vehicles coming towards each other at a crossing of equal roads, one turning left, the other going
      straight on
    Then the one turning left waits at its stop line until the oncoming one is through
    And when both turn left, the first to arrive goes (on the 4-way crossing their ways pass each other: both go)

  Scenario: Stop lines lie before the junction area  [TestRightOfWayNetwork.testAreaStopLinesLieBeforeTheSplitClearOfEveryOtherLane, TestRightOfWayComparison]
    Given the 4-way crossing (lanes 4 m apart) and the user's rigs in four arrangements: two opposing left-turners;
      the same with cross traffic; 12 from all four directions; a queue of left-turners against oncoming traffic
    Then each waits at a stop line before the junction area, clear of every other lane and of the others' trailers
    And no one locks up, rule A holds and no one touches anyone
    And with the stop lines before every merge instead (inside the crossing) they lock up or break rule A in 3 of
      the 4 cases
