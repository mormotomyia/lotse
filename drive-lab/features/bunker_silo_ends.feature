Feature: Only bunker silos open at both ends (decided by the user 2026-12-15)
  The unloaders drive through a bunker silo (Fahrsilo) while they tip. A silo closed at one end is not wanted at all.
  The game's silo has only its two side walls as nodes; whether an end is closed is in its shape only. The Lotse looks
  the way Courseplay does: a ray along the silo's middle from each end towards the other (team.SiloEnds).
  This file is the same in the branches bunker-silo and order-window.

  Scenario: A bunker silo is used only when it is open at both ends  [TestSiloEnds]
    Given a bunker silo of the game: its inner area by three corners
    When a ray along its middle, 2 m above the ground, from 2 m inside one end towards the other, hits the silo itself
    Then that other end is closed
    And a silo with an end closed is not used, and the Lotse says why in plain words
