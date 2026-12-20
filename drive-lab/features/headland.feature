Feature: The chopper cuts the headland itself (lesson 5: driving together)
  In the game nothing is cut at the start. One chopper with its unloaders begins at the gate, cuts the headland from the
  outside inwards and goes on with the field inside, round it and always tighter, or in a bed (field_pattern.feature).
  Agreed with the user on 2026-12-14 (orders.feature). Several choppers on one headland come later.
  A field says how much of it is cut already: all of its headland (as before), or nothing (roundsCut = 0).

  The outermost round is narrow: 7.5 m that are cut and 4 m of grass. Nobody can turn round in it, and there is one way
  only, round the field with the maize on the right. So:
    - The chopper cuts up to the corner, backs straight up 9 m and goes round in a bend through the maize. (The corner it
      turns in on the field inside, chopper_corner.feature, needs 15 m beside its row.) The headland's other rounds the same.
    - The unloader behind it comes out onto the grass before the corner, so the chopper backs up past it.
  A field is open to the outside nearly everywhere (decided by the user on 2026-12-15): there are roads and tracks round
  it, one drives onto it and off it at many places, not only through one gate. So a full unloader that cannot turn round
  inside leaves the field outward over its edge, to the way round it, and takes the load away. (In the lab: open ground
  `openAround` m wide beyond the grass, a field road on it that leads to the gate's road.)

  Background:
    Given a rectangular field with nothing cut, 4 m of grass round it and a gate to the road
    And open ground round the field, with a field road on it that leads to the gate's road
    And a chopper with a 7.5 m header and two unloaders, each a Fendt 1050 with a Cargos 750 (44500 litres)

  Scenario: As wide as the rigs need to turn  [TestHeadland.testAsManyRoundsAsTheRigsNeed]
    Then the headland is 3 rounds for a Fendt 1050 with a Cargos 750, and 4 with an Axion 960 or a Cargos 760
    And that comes from driving the turn round the corner of the field inside in thought, no table says it

  # (2026-12-16: they stood a minute before the chopper set off, 54 s of it for the junctions of the roads near the field)
  Scenario: The crew sets off soon  [TestFieldWork.testTheCrewSetsOffSoon, TestHeadland.testTheRoundsAreKept, TestRealJunctionAreas.testTheSameAsLookingAtAllPaths, TestTurnOrder.testItChargesAboutWhatItCosts]
    Given a field with nothing cut by the road of the network, the chopper by it, and 1 ms of thinking a frame
    When the player gives the order
    Then the chopper sets off within 12 s of game time, with Fendt 1050s and Cargos 750s and with Axion 960s and Cargos 760s
    And a second order with the same rigs in the same game sets off within 6 s: the rounds are known from the first one
    And the junctions of the roads near the field are worked out while they drive to their places, the same as before
    And the headland has as many rounds as when they are worked out anew
    And who goes first round the corner in thought charges the thinking about what it costs, no frame gets longer for it

  Scenario: The headland first: from the gate round to the gate, then further in  [TestPattern.testTheHeadlandGoesFromTheGateRoundToTheGate, TestPattern.testAfterTheHeadlandTheSpiralOrTheBed]
    Then the first round begins at the gate and ends there, and what stood beside the gate is cut last
    And the next round begins at the next corner, each one further in, then the spiral or the bed
    And every square metre is cut

  Scenario: In by the gate  [TestHeadland.testInByTheGate]
    When they set off
    Then the chopper drives in by the gate in a bend onto the outermost lane, and cuts from there on
    And its unloaders come in behind it, and nobody leaves the field but through the gate

  Scenario: A whole field from nothing cut  [TestHeadland.testAWholeField]
    Given fields of 120 m by 130 m and 120 m by 200 m, the gate in a long or a short side
    Then all of it is harvested into the wagons, none beside them
    And nobody drove through standing maize, touched another, broke rule A or left the field except through the gate

  Scenario: Other rigs  [TestHeadland.testOtherRigs]
    Given an Axion 960 with a Cargos 760
    Then the whole field is harvested just so, with one round of headland more

  Scenario: The bed after the headland  [TestHeadland.testTheBedAfterTheHeadland]
    Then the chopper cuts the rest up one long side and down the other, and nothing along the short ones

  Scenario: Behind the chopper in the first round, beside it from the second one on  [TestHeadland.testBehindThenBeside]
    Then in the first round the one at the pipe drives behind the chopper
    And from the second round on it drives beside it, on the harvested side

  Scenario: The corner with no room behind it  [TestHeadland.testTheCorner]
    When the chopper has cut up to a corner of the headland
    Then it backs up once, with the unloader standing still beside it, and goes round through the maize
    And it does not stand for longer than a few seconds

  Scenario: Full in the first round  [TestHeadland.testFullInTheFirstRound]
    Given a field of 200 m by 300 m: the first round fills more than one wagon
    When the first wagon is full
    Then the chopper stops for a moment, well before a corner, and the empty one drives past the full one to the pipe
    And the full one leaves the field outward over its edge, to the way round it, and takes the load away
    And nobody reversed but the chopper at the corners

  Scenario: More than the wagons hold in the first round  [TestHeadland.testMoreThanTheWagonsHoldInTheFirstRound]
    Given one unloader, and a first round of more than its wagon holds
    Then they set off all the same: nobody refuses the field for it
    And when its wagon is full it leaves the field outward over its edge, the chopper waits for it to come back
    And the whole field is harvested, nobody reversed but the chopper at the corners

  Scenario: No way off round the corner inside on the second round  [TestHeadland.testOutOverTheEdgeOnTheSecondRound]
    Given an Axion 960 with a Cargos 760, or a Fendt 930 with a Cargos 760, on fields of 160 m by 220 m and 230 m by 180 m
    When the one at the pipe is full on the second round, where the corner ahead is too tight for its rig
    Then it leaves the field outward over its edge, to the way round it, and takes the load away
    And the whole field is harvested just so

  # (2026-12-15: 160x220, Axion 960 + Cargos 760: 98 % full it stood with its front beside the header, gap -0.08 m)
  Scenario: Nearly full before a corner through the maize  [TestHeadland.testNearlyFullChangesBeforeTheCorner]
    Given a field of 160 m by 220 m and Axion 960s with Cargos 760s
    When the one at the pipe would be so full at a corner through the maize that it stood with its front beside the header
    (the fuller, the further back into its wagon the pipe aims, the further ahead it stands)
    Then while the chopper backs up it stands further back, the pipe aiming further forward into its wagon: nothing flows then
    And its front stays behind the header, nobody comes closer to the chopper than rule A allows

  Scenario: One unloader, and three  [TestHeadland.testOneUnloaderAndThree]
    Given a field of 120 m by 130 m
    Then with one unloader the chopper waits while that one unloads, and with three the third one comes when it is needed

  # (2026-12-15: real fields lie beside roads; by the network's road there was no way off in round 2)
  # (2026-12-15: the run of 200 m by 300 m by road drove through the maize: a road of the network ran through the field)
  Scenario: A field over a road is no field by a road  [TestHeadland.testAFieldOverARoad]
    Given a field placed in the lab where a road of the network runs through it
    Then the lab refuses it: the field lies over the road network
    And placed where no road runs through it, it is harvested just so

  Scenario: Out over the edge to the road beside the field  [TestHeadland.testOutOverTheEdgeToTheRoad]
    Given a field of 120 m by 200 m with the road of the network along one side, its gate there, and two unloaders
    When a full one has no way off inside round the corner ahead
    Then it leaves the field over its edge at a nearby place where a track can join that road, not only at the gate
    And from there it drives by road to the silo, and comes back by the gate
    And the whole field is harvested just so

  # (the user's decision holds by roads too, 2026-12-15)
  Scenario: Open ground round a field by a road  [TestHeadland.testOpenGroundByARoad]
    Given a field by the road of the network with open ground round it: one of 120 m by 200 m with one unloader, and one
      of 230 m by 180 m with two, full at a corner far from the road
    When a full one has no way off inside
    Then it leaves the field over its edge onto the open ground, past the standing chopper on the first round too, and
      along it to the nearest place where a track joins the road; from there by road to the silo, back by the gate
    And the whole field is harvested just so

  # (any number of unloaders per chopper: 2026-12-15)
  Scenario: Three unloaders on bigger fields  [TestHeadland.testThreeUnloadersOnBiggerFields]
    Given fields of 120 m by 200 m and 200 m by 300 m, the gate in a long side, and three unloaders
    When a full one leaves over the edge of the field while the third one comes in along the gate's road
    Then only one of them is where the way over the edge joins that road at a time, as at the gate
    And one that follows the crew round on the first round sets off round the corner as soon as they turn there
    And if it is too far on by then to come out onto the grass before the corner, it keeps to its way and looks for another
    And the whole field is harvested just so

  Scenario: One that comes back waits outside the gate while the crew comes by  [TestHeadland.testOneThatComesWaitsOutsideTheGate]
    Given a field of 230 m by 180 m, the gate in a long side, and Axion 960s with Cargos 750s
    When one comes back to the gate while the crew on the first rounds of the headland comes towards it
    Then it waits outside the gate until they are by: it would not get across their lanes before them
    And it never stands on their lanes in front of the one at the pipe, nobody breaks rule A

  # (2026-12-15: 120x200 by road with three: the third one, come in by the gate on its way to a place beside row 10, stood on
  # the outer lane 3.5 m beside the lane of the one at the pipe, ahead of the crew: rule A twice, down to 4.38 m of 5 m)
  Scenario: Three unloaders by a road with open ground round the field  [TestHeadland.testThreeUnloadersByARoad]
    Given a field of 120 m by 200 m by the road of the network, open ground round it, and three unloaders
    When one comes in by the gate on the second round to wait for the crew beside a row ahead of them
    Then it waits where the crew passes it with rule A kept: nobody comes closer to the one ahead than rule A allows
    And the whole field is harvested just so

  Scenario: A field by a road  [TestHeadland.testByARoad]
    Given a field beside a road, its silo a marker of the network
    Then the chopper and its first unloader set off at the gate, and the second one comes by road from the silo
    And the whole field is harvested just so

  # (the user's fields 14a and 22 and five others stood for good there, 2026-12-20)
  Scenario: Too late to follow the crew round, it waits before the gate  [TestAlone.testItWaitsInTheTrackBeforeTheGate, TestHeadlandByRoad.testItWaitsBeforeTheGate]
    Given an empty one still in the track before the gate, and the crew is round the first corner before it can follow
    Then it waits there and looks for another place, it does not park in the one lane there is
    And one that stands in that lane all the same leaves the field over its edge

  Scenario: Nobody is sent round behind a crew that is back before him  [TestAlone.testHowLongUntilTheyAreRound]
    Given a big field, the crew well on its way round the first time
    When an empty one could follow it only with nearly a whole round
    Then it waits before the gate until they have come by, if they would be there before it is round

  Scenario: Who waits at the gate keeps off the other one's way  [TestAlone.testItKeepsOffTheWayOfTheOneAtTheGate]
    Given a full one that wants out while an empty one comes in
    Then it waits where the other one does not come by, not only outside the circle round the gate

  Scenario: In past one that leaves over the edge  [TestAlone.testOneThatComesInKeepsOffTheWayOutOverTheEdge, TestFieldWork.testTheChopperBeginsWhereItStands]
    Given a full one on its way out over the edge where a track joins the road, beside the gate
    When an empty one comes in across that way
    Then it stops before it; is it on it already, the full one waits

  Scenario: Out past one that waits in the track  [TestAlone.testNotByTheGateWhileTheTrackIsTaken]
    Given the track out of the gate turns off over the place where an empty one waits to come in
    When a full one leaves while one waits there
    Then it leaves over the edge elsewhere, if there is such a place

  Scenario: Back to a chopper that stands shortly after a corner  [TestHeadlandByRoad.testBackToAChopperAfterACorner]
    Given a chopper that waits for an empty wagon 40 m after a corner of the first round
    Then the wagon comes onto the lane nearer to it, with room to come out of its bend straight

  Scenario: Back to a chopper alone in the first row  [TestHeadlandByRoad.testBackToAChopperInTheFirstRow]
    Given nobody is at the pipe
    Then the one that comes keeps to the side of the lane the first one has: it does not change over past its place

  Scenario: Out over the edge to the gate's own track  [TestAlone.testWhereOneLeavesOverTheEdge, TestHeadlandByRoad.testOutToTheGatesOwnTrack]
    When a full one finds no way off inside
    Then it leaves over the edge where a track joins the road, but only from where it gets to the silo
    And if there is no such place, round over the open ground to the track of the gate

  @wanted
  Scenario: One unloader on a big field  [wanted]
    Given one unloader, and a first round of more than its wagon holds
    Then the chopper makes it room to turn round before it is full

  @wanted
  Scenario: A field closed at its edge  [wanted]
    Given a field with a building, a fence or no ground outside along a side of it
    Then a full one does not leave it over that side
    (Today, without open ground round the field, a full one on the first round follows the others round to the gate.)

  @wanted
  Scenario: Some of the headland cut already  [wanted]
    Given a field where the player has cut the first round himself
    Then the chopper begins with the second one
