Feature: How much a rig carries and whether its power is enough for it
  Asked for by the user on 2026-12-18: in the Lotse's windows the player sees for each rig how much it can take, how much
  is in it now, and how its power fits its weight when it is full. Decided by the user the same day: the power is shown
  as hp per tonne of the full rig (not the shop's "needed power", not the engine load measured while it drives); the load
  shows what is in it as well as how much goes in; only in the Lotse's windows (Left Alt + L), nothing on the screen
  while driving; under the list, what all unloaders of the order take together.
  The limits of the colours are mine to set (the user, 2026-12-18): from the game's own motor code, a full rig on a
  10 % slope on the road: green if it holds 20 km/h there, red if it falls below 10 km/h. Measured 2026-12-18
  with the game's own motor and automatic: green from 10 hp per tonne, red below 5 (order.Loads).

  Background:
    Given the player has a Fendt 1050 Vario with a Cargos 750 and a Jaguar 990

  Scenario: The rig the player sits in shows its load  [TestLoads.testTheLoadOfARig, TestDeskLoads.testTheWindowShowsLoadAndPower]
    When the player sits in the Fendt with 32400 l of chopped maize in its 50000 l wagon and opens the Lotse
    Then the window shows "32.400 von 50.000 l (65 %, etwa 10 t)"
    And a bar filled to 65 %

  Scenario: The power of a rig, in hp per tonne of the full rig  [TestLoads.testHpPerTonneOfTheFullRig, TestDeskLoads.testTheWindowShowsLoadAndPower]
    Then the weight is the tractor and all that hangs on it, empty, and the wagon full of the crop it hauls
    And the crop is that of its order; a rig in no order: what is in it, else what was in it last, else chopped crop for a
      loader wagon and wheat for any other
    And the window shows the tractor's power divided by that weight, as "14 PS pro Tonne", more is better
    And a bar that is green with enough power for it, yellow when it is tight, red when it is too weak

  Scenario: A rig that carries nothing  [TestLoads.testARigWithoutATank, TestDeskLoads.testTheWindowShowsLoadAndPower]
    When the player sits in the Jaguar
    Then the window says it has no tank instead of a load
    And its hp per tonne is that of the chopper and all that hangs on it

  Scenario: Every rig in the list  [TestDeskLoads.testTheListShowsLoadAndPower, TestGameWindows.testLoadAndPowerInTheWindows]
    When the player opens the list of all rigs
    Then each row shows the load short, as "32.400 / 50.000 l", and the hp per tonne with its colour

  Scenario: What the unloaders of the order take together  [TestDeskLoads.testTheSumOfTheOrder, TestGameWindows.testLoadAndPowerInTheWindows]
    Given an order for field 12 with the Jaguar and two Fendt with a Cargos 750 each
    When the player opens the list
    Then under the list it says "Feld 12: 2 Abfahrer, zusammen 100.000 l"
    And without an order there is no such line

  Scenario: What it reads of the game  [TestGameWindows.testLoadAndPowerFromTheGame]
    Then the power is the motor's peak power as the game works it out from the motor's torque curve
    And the empty weight is the default mass of every part of the rig, the load is its capacity in litres times the
      crop's mass per litre, and what is in it now is its fill level
    And a vehicle of some mod with no motor the game knows, or no mass, shows no hp per tonne instead of breaking the window

  Scenario: Numbers as the player writes them  [TestDeskLoads.testNumbersInThePlayersLanguage]
    Then thousands are set apart as in the player's language: "50.000" in German, "50,000" in English
