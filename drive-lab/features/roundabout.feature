Feature: A roundabout (asked for by the user 2026-12-08)
  4 arms, each a road with one lane each way (right-hand traffic). From every arm 2 vehicles come in, 8 in all; each
  wants the 2nd exit (straight on) or the 3rd (left). They drive round counter-clockwise as seen on the game's map
  (north up). The priority is the German one (Zeichen 205 + 215): whoever is in the ring has the right of way;
  whoever wants in waits at its stop line until it can get in with rule A's gap to the one in the ring ahead and
  without making anyone in the ring brake for it. Rule A (5 m + reaction + braking distance, along the own way) holds
  for everyone at all times.
  The first step (decided by the user 2026-12-08: "we see how broken it is, then we think about how to fix it"): drawn
  courses with lesson 2's rules only, no roundabout priority. It is kept as it was, marked open (it locks up):
  challenges/l2-7-kreisverkehr, with one chopper among the eight.
  Then lesson 3: the roundabout as an AutoDrive network (networks/roundabout.xml) with the right of way of
  right_of_way.feature (the ring's lanes rank above the arms, stop lines before the junction areas, rule D). Its run,
  challenges/l3-1-kreisverkehr, passes.

  Scenario: Eight vehicles, four arms, two from each, straight on or left  [TestRightOfWayScenarios.testEightInTheRoundaboutAllStartingAtOnce, TestNetworkRoundabout, TestChallenges.test_the_roundabout_challenge_is_drawn_as_the_feature_asks]
    Given the roundabout with its ring's middle line 20 m round its centre and four arms north, east, south, west
    And from each arm two of the user's rigs one behind the other (Fendt 1050 + Cargos 750 / 760, Axion 960
      + Cargos 760)
    And each wants the 2nd or the 3rd exit
    When all drive
    Then everyone leaves the roundabout at its own exit and reaches the end of its way
    And no one entering makes anyone in the ring brake for it: an entering vehicle only goes when the ring is clear
    And rule A holds for everyone at every moment, and no one touches anyone
    And no one waits for ever: all are through within the time the scenario allows

  Scenario: The ring has the right of way even when the one entering comes first  [TestRightOfWayScenarios.testTheRingGoesFirstEvenIfTheOneEnteringWouldBeThereFirst, TestRightOfWayNetwork.testTheRingGoesFirst]
    Given one vehicle in the ring and one at the entry that would reach the merge point a little earlier
    When both drive
    Then the one at the entry waits at its stop line and goes in behind the one in the ring
