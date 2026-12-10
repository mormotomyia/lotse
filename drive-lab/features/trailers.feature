Feature: Trailers with several axles and forced steering, as the game computes them
  A trailer is data: its axles (distance behind the hitch, steer scale, steering limit) and the game's steering
  rules. The Claas Cargos 750 (2 axles, rear counter-steered) and 760 (3 axles) are the extreme case the user drives;
  the user decided on 2026-12-08: the model is general, any wagon is only other numbers.
  The game (FS25 Attachable / WheelPhysics, read 2026-12-08): the axle angle A follows articulation x speed factor,
  at most 60 deg/s; speed factor = 1 - (v - startSpeed) / (endSpeed - startSpeed) in km/h, clamped to 0..1; while
  reversing A goes to 0 unless the wagon steers backwards; below 0.25 km/h A stays. Each steered wheel turns
  clamp(A x scale, -rotMax, rotMax).
  The trailer turns so that the tyres' side slip balances about the hitch (equal tyres): yaw rate from
  sum(d_i (v - u tan delta_i)) / sum(d_i^2). Tests: in brackets on each scenario (tests/test_vehicles.lua).

  Scenario: A one-axle trailer is the trailer we had  [TestVehicles.testTheRigDrivesStraightAndItsTrailerFollowsInLine, TestVehicles.testForwardsOnACircleTheTrailerSettlesInside]
    Given a trailer with one fixed axle 6 m behind the hitch
    Then it follows the hitch as before (a tractrix)

  Scenario: Two fixed axles act as one axle in between  [TestVehicles.testTwoFixedAxlesActAsOneInBetween]
    Given a trailer with fixed axles 6 m and 8 m behind the hitch
    When the rig drives round a circle
    Then the trailer settles as a one-axle trailer with its axle (36 + 64) / (6 + 8) m behind the hitch

  Scenario: The Cargos 750 steers its rear axle against the turn  [TestVehicles.testTheCargos750SteersItsRearAxleAgainstTheTurn]
    Given the Cargos 750 behind the tractor
    When the rig drives round a circle at 10 km/h
    Then the rear wheels turn -0.7 x articulation x (1 - 10/90), at most 15 degrees
    And the trailer cuts in less than with its rear axle fixed

  Scenario: Faster, the steering fades out  [TestVehicles.testTheSteeringFadesWithSpeed]
    Given the Cargos 750 at 36 km/h on a wide bend
    Then the rear wheels turn 0.6 times as much as standing still would make them

  Scenario: Backing up, the Cargos straightens its axle  [TestVehicles.testBackingUpTheCargosStraightensItsAxle]
    Given the Cargos 750 with its rear wheels turned
    When the rig backs up
    Then the wheels turn straight at 60 degrees per second
    And the trailer then turns like a wagon with two fixed axles

  Scenario: The Cargos 760 steers its front axle with the turn, its rear against it  [TestVehicles.testTheCargos760SteersFrontWithRearAgainst]
    Given the Cargos 760 on a circle
    Then the front wheels turn 0.2 x the axle angle, at most 20 degrees, the same way as the tractor
    And the rear wheels turn -0.7 x the axle angle, at most 15 degrees, the other way

  Scenario: A wagon that steers backwards too keeps steering when reversing  [TestVehicles.testAWagonThatSteersBackwardsKeepsSteering]
    Given a wagon with backwards steering
    When the rig backs up with a fold
    Then its steered axle keeps its angle from the articulation

  Scenario: The user's tractors, as the game has them  [TestVehicles.testTheUsersTractors]
    Given the Fendt 1050 Vario, the Fendt 930 Vario and the Claas Axion 960
    Then each has its wheelbase, its turning radius at full lock, its trailerLow hitch behind the rear axle and its
      joint's yaw limit from the game's files:
      | tractor   | wheelbase | radius | hitch  | articulation limit |
      | fendt1050 | 3.310 m   | 6.10 m | 0.849 m | 50 deg |
      | fendt930  | 3.162 m   | 5.03 m | 0.814 m | 50 deg |
      | axion960  | 3.164 m   | 4.57 m | 0.745 m | 45 deg |
    And on full lock the rig runs round its turning radius
