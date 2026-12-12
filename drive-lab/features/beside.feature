Feature: The unloader drives beside the chopper (lesson 5: driving together)
  The user's plan (2026-12-08): first learn to drive, then "driving next to something or behind something", the
  chopper (Haecksler) and the loader wagon together. This is the first part: beside the chopper, the pipe over the
  wagon; the user watched it and approved it (2026-12-12: "Ja, passt so"). The turn at the end of a row: row_end.feature. Not yet here: driving behind the chopper (the opening cut), changing wagons.

  From the game's files (read 2026-12-12):
    - the pipe (Jaguar 990 TT) turns above the chopper's front axle, up to 110 degrees each way from straight back;
    - the game aims the pipe at one point of the wagon: at its front until it is 25 percent full, then moving back
      with the filling to its rear end when it is full (Cargos 750: 1.9 m to 9.3 m behind the hitch).
  So the unloader moves forwards along the chopper while it fills.
  Assumed, not in the files: the pipe throws the crop at most 12 m from where it turns.

  The rules agreed before hold (features/unloader_position, chopper_escort): 7 m from middle to middle, more with a
  wide header; as fast as the chopper; catching up with at most 40 km/h; the chopper waits rather than harvest
  without its wagon. Rule A holds for whoever is ahead on either one's way.

  Background:
    Given a chopper with a 7.5 m header that harvests along its whole course
    And a Fendt 1050 with a Cargos 750 beside it on the harvested side
    And the lab checks at every moment, on its own, whether the pipe reaches the point it is aimed at

  Scenario: Beside the chopper on a straight  [TestBeside.testOnAStraightThePipeIsOverTheWagonAllTheWay]
    When both drive 200 m at 10 km/h
    Then the pipe reaches the wagon at every moment the chopper harvests
    And the unloader keeps its place: at most 0.5 m too far ahead or behind, once it has set off

  Scenario: The wagon fills from the front to the back  [TestBeside.testTheUnloaderMovesForwardsWhileTheWagonFills]
    When the wagon fills from empty to 95 percent
    Then the unloader ends more than 6 m further ahead beside the chopper than it started

  Scenario: Through bends, on the inside and on the outside  [TestBeside.testThroughBendsOnBothSides]
    Given the chopper drives an S of a right and a left bend of 25 m radius
    Then the unloader on the inside drives slower than the chopper, the one on the outside faster
    And the pipe reaches the wagon at every moment

  Scenario: The chopper stops and drives on  [TestBeside.testTheChopperStopsAndDrivesOn]
    When the chopper brakes to a standstill and drives on 10 s later
    Then the unloader stands beside it meanwhile, still under the pipe, and drives on with it

  Scenario: The unloader comes up from behind, the chopper waits for it  [TestBeside.testItComesUpFromBehindAndTheChopperWaits]
    Given the unloader starts 60 m behind its place
    Then it drives up with more than 20 km/h and at most 40 km/h
    And the chopper does not harvest a metre before the pipe reaches the wagon
    And the unloader does not shoot past its place by more than 1 m

  Scenario: The unloader is held up: the chopper stops in time  [TestBeside.testTheUnloaderIsHeldUpAndTheChopperStopsInTime]
    When the unloader has to stop while both drive at 10 km/h
    Then the chopper stops before the wagon is out of the pipe's reach
    And it drives on when the unloader comes back

  Scenario: A fast chopper  [TestBeside.testAFastChopper]
    Given the chopper harvests at 20 km/h
    Then the unloader keeps up and the chopper is never slowed down by it

  Scenario: A wide header: further to the side  [TestBeside.testAWideHeaderNeedsMoreRoom]
    Given the chopper has a 10.5 m header
    Then the unloader drives further out, with at least 1 m of air between header and wagon

  Scenario: A bend too tight to drive beside it  [TestBeside.testABendTooTightForTheInsideIsSaidBeforehand]
    Given a bend of 12 m radius towards the unloader
    Then it is known before they set off that the unloader cannot stay beside the chopper there, and where

  Scenario: The wagon is full and no other one is there  [TestBeside.testTheWagonIsFullTheChopperSlowsDownAndStops]
    Given the wagon gets full before the chopper's course ends
    Then the chopper drives at its full speed up to 98 percent, slows down gently from there and stands when it is full
    And no crop is lost

  Scenario: All the user's rigs  [TestBeside.testEveryRigOfTheUserKeepsItsPlace]
    Given the Fendt 930, the Fendt 1050 and the Axion 960, with the Cargos 750 and the Cargos 760
    Then every one of them stays under the pipe through the S

  @wanted
  Scenario: Too far ahead, the unloader backs up to its place  [wanted]
    Given the unloader stands too far ahead for the pipe and the chopper waits
    Then the unloader backs up until the pipe reaches the wagon

  @wanted
  Scenario: Behind the chopper where no side is free  [wanted]
    Given the opening cut, or a bend too tight to stay beside
    Then the unloader drives behind the chopper and the pipe points back
