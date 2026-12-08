Feature: A roundabout (asked for by the user 2026-12-08)
  FIRST STEP (decided by the user): built with today's rules only (rule A and lesson 2's merge rule), no roundabout
  priority yet: "we see how broken it is, then we think about how to fix it". The priority below is the target, not
  yet a rule.
  4 arms, each a road with one lane each way (right-hand traffic). From every arm 2 vehicles come in, 8 in all; each
  wants the 2nd exit (straight on) or the 3rd (left). They drive round counter-clockwise as seen on the game's map
  (north up). The priority is the German one (Zeichen 205 + 215): whoever is in the ring has the right of way;
  whoever wants in waits at the entry until it can get in with rule A's gap to the one in the ring ahead and without
  making anyone in the ring brake for it. Rule A (5 m + reaction + braking distance, along the own way) holds for
  everyone at all times. A way is data: its points carry a priority (the ring higher than the arms); where two ways
  meet, the higher priority goes first; equal priority: the merge rule of lesson 2.

  Scenario: Eight vehicles, four arms, two from each, straight on or left
    Given the roundabout with its ring's middle line 20 m round its centre and four arms north, east, south, west
    And from each arm two vehicles one behind the other: the user's rigs (Fendt 1050 + Cargos 750 / 760, Axion 960
      + Cargos 760) and one chopper
    And each wants the 2nd or the 3rd exit
    When all drive
    Then everyone leaves the roundabout at its own exit and reaches the end of its way
    And no one entering makes anyone in the ring brake for it: an entering vehicle only goes when the ring is clear
    And rule A holds for everyone at every moment, and no one touches anyone
    And no one waits for ever: all are through within the time the scenario allows

  Scenario: The ring has the right of way even when the one entering comes first
    Given one vehicle in the ring and one at the entry that would reach the merge point a little earlier
    When both drive
    Then the one at the entry waits and goes in behind the one in the ring
