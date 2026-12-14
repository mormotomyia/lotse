Feature: Several vehicles at once: following with a safe gap (stage 2)
  Rule A, decided by the user 2026-12-08, holds for every vehicle at every moment:
    gap >= 5 m + v x 1 s + v^2 / (2 x its deceleration)
  The gap is measured along the vehicle's own way: from its front to where the first other vehicle's outline is on
  that way (as wide as the vehicle). Whoever is ahead could stop dead; everything below the gap is wrong ("komplett
  Troll"). Each vehicle publishes the way it is going to drive (central reservation, decided 2026-12-06); each finds
  who is on its own way ahead. A vehicle beside its way is no one to brake for.
  The lab checks rule A on its own, from the recorded run: any moment below the gap fails the challenge.

  Background:
    Given vehicles each with their own course, driver and speed
    And the lab moves them all together in the same time steps

  Scenario: A faster vehicle catches up and stays behind  [TestFollowing.testAFasterVehicleCatchesUpAndStaysBehind]
    Given a rig at 2 m/s and 60 m behind it on the same straight a rig at 4 m/s
    When both drive
    Then the rear rig slows down to 2 m/s before its gap gets below rule A
    And it never is closer than rule A allows
    And it does not hang back much further: at most 3 m more than rule A asks

  Scenario: The one ahead stops; the one behind stops 5 m behind it  [TestFollowing.testTheOneAheadStopsAndTheOneBehindStops5mBehindIt, TestFollowing.testAParkedVehicleStaysAnObstacleForTheOneWhoseWayGoesOnPastIt, TestFollowing.testAParkedVehicleJustBeyondTheEndOfMyCourseIsOnMyWay]
    Given two rigs on the same straight, the front one's course ends 50 m ahead
    When both drive
    Then the rear rig stops between 5 m and 6 m behind the front one's rear
    And when the front one drives on again, the rear one follows

  # (2026-12-14: in the yard one crept on a metre while the other's wagon still came round the bend)
  Scenario: Who waits at a merge stays until the other one's wagon is past too  [TestTraffic.testTheStopLineStaysUntilTheFirstOneIsPast]
    Given a rig waits for another one that turns in front of it
    When the place where the two ways meet moves on ahead, as the first one's front has passed
    Then the one waiting stays at its line until all of the first one is past where it first waited for it

  # (2026-12-14, fields 6 and 27 and 900x300-3-near of tools/sweep_several.lua: two full ones from two lanes into one gate)
  Scenario: In a bend right behind a merge the first one's wagon comes back towards the other one  [TestFollowing.testTwoLanesIntoOneGateOneAfterTheOther]
    Given two rigs on two lanes 3.6 m apart that turn off into the same gate, one behind the other
    When the first one's wagon cuts the corner
    Then the second one has kept behind it since the merge, with the gap of rule A all the time

  Scenario: A convoy of three through waves  [TestFollowing.testAConvoyOfThreeThroughWaves]
    Given a rig, a chopper and a rig one behind the other on the wave course
    When all drive
    Then no one is closer to the one ahead than rule A allows, in the bends too

  Scenario: Two ways merge: the first at the merge point goes first  [TestFollowing.testTwoWaysMergeTheFirstAtTheMergePointGoesFirst, TestFollowing.testTwoWaysMergeTheOneFromTheSideIsEarlier, TestFollowing.testTwoWaysMergeAtAShallowAngleNearlyAtOnce, TestFollowing.testAQueueAtACrossingDoesNotLock]
    Given two rigs on two ways that join into one
    And one of them reaches the merge point earlier
    When both drive
    Then the earlier one goes first and the other falls in behind it with the gap of rule A
    And they never touch

  Scenario: A vehicle beside the way is no one to brake for  [TestFollowing.testAVehicleBesideTheWayIsNoOneToBrakeFor]
    Given two rigs on parallel straights 8 m apart, side by side
    When both drive
    Then neither slows down because of the other

  Scenario: The lab catches a breach of rule A  [TestFollowing.testTheLabCatchesABreachOfRuleA]
    Given a recorded run in which a vehicle was closer than rule A allows
    Then the challenge fails and says who, when and by how much
