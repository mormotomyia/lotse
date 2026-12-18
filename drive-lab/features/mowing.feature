Feature: Mowing: the mowers cut the grass, then the rakes lay it into swaths
  Asked for by the user (2026-12-18): a tractor with a mower was "of no use" to the Lotse, as it neither harvests nor carries
  a crop (order.Kinds). Mowing becomes a work of its own. Decided by the user the same day:
  - The way over the field: headland rounds first, then straight lanes back and forth along the long side (as done for real,
    and the swaths lie straight for raking and picking up later). Odd edges go into the headland, as for chopping
    (fs25-lotse-field-shapes).
  - Several mowers drive as one staggered team (echelon): each a little behind the one before and one working width to the
    side, so together they mow one wide strip, and they turn together.
  - Rakes in the same order: they wait until the whole field is mown, then lay the grass into swaths. The user has wide rakes.
  - Picking the grass up and taking it to the silo is later, a work of its own. Tedding (for hay) is not part of it.
  In the game a mower is what has the game's Mower specialization, a rake what has its Windrower one (not the Tedder).
  Scenarios marked @wanted are asked for and not built yet. My proposals in it were all confirmed by the user (2026-12-18).

  Background:
    Given the player has a field of 600 m by 200 m with grass ready to mow

  Scenario: A mower and a rake get their roles by what they are  [TestKinds.testMowersAndRakes, TestOrder.testMowingRoles, TestDesk.testAMowingOrder, TestGameWindows.testMowersRakesAndGrass]
    Given an order "mow" for the field
    When the player puts a tractor with a front and a rear mower into it, and a tractor with a rake
    Then the mower rig mows
    And the rake rig lays the grass into swaths
    And the player did not have to say so

  Scenario: What does not fit has no role  [TestOrder.testWhatDoesNotFitMowingHasNoRole, TestDesk.testAMowerInAHarvestOrderAndAChopperInAMowingOrder]
    Given an order "mow" for the field
    When the player puts a forage harvester or a tractor with a loader wagon into it
    Then it has no role there, and its window says that it is of no use for this work
    And a mower put into an order "harvest" has no role there either

  Scenario: The work follows from the rig  [TestPlaces.testMowing, TestDesk.testAMowingOrder, TestDesk.testMowingIsAWorkToChooseWhereGrassStands, TestGameWindows.testMowersRakesAndGrass]
    Given the player has chosen a field on the map where grass is ready to mow
    When he opens the window in a mower rig
    Then the work is "mow", and nothing else can be chosen: the mower decides it
    And in a rig without a mower or a harvester he can choose mowing, as well as chopping the grass
    And nothing is hauled, so the order needs no silo

  Scenario: No mower, no start  [TestOrder.testMowingStartsWithAMowerOrARake, TestDesk.testWhyMowingCannotStart]
    Given an order "mow" with only a rake in it, and grass standing on the field
    Then it cannot be started, and the window says that a mower is missing
    And where the whole field lies mown already the rake alone may start it, and a mower alone may not: a rake is missing

  # (2026-12-18: one mower is driven; several and the rakes are not built yet)
  Scenario: What the Lotse does not drive yet  [TestCrewsCalls.testWhatItDoesNotStart, TestMowingWork.testAnOrderToMowThroughTheCrews]
    Given an order "mow" with two mowers in it, or with rakes only
    When the player starts it
    Then it does not start, and the window says that so far the Lotse drives one mower per order, or no rakes
    And an order with one mower and a rake starts: the mower mows, the rake stays where it is

  # (the player has mown by hand, or the mowers have finished an earlier order)
  @wanted
  Scenario: Grass already lying: the rakes alone  [wanted]
    Given the whole field is mown and nothing stands any more
    When the player starts an order "mow" with only rakes in it
    Then the rakes lay the grass into swaths, as after mowing

  Scenario: One mower: the headland first, then lanes back and forth  [TestMow.testAsManyRoundsAsItNeedsToTurnIn, TestMow.testTheHeadlandFirstThenLanesAlongTheLongSide, TestMow.testDrivenEverySquareMetreIsMown, TestMowingWork, TestGameVehicle.testATractorWithMowersFrontAndRear, TestGameCrew.testAnOrderToMowDrivesARealMower]
    Given an order "mow" with one mower 9 m wide
    When it is started
    Then the mower drives to the field and mows round its edge, as many rounds as it needs to turn in
    And a front and a rear mower on one tractor mow as wide as both together
    And then it mows straight lanes back and forth along the long side, turning on the headland
    And every square metre of grass is mown, the lanes overlap by at most 0.3 m
    And no wheel of it is on grass that still stands, except where its own mower cuts in front of it
    And where it does not mow it drives 6.5 km/h at most (faster, it swings past the next lane out of its bend)
    And its tools are down where it mows: it waits for them where they are not yet
    And at the end it folds them where it stands

  # (the user, 2026-12-18, seeing it back up at the end of every lane: "leave out a lane, that is much smarter")
  Scenario: Lanes: one left out, no backing up at their ends  [TestMow.testItLeavesOutEveryOtherLaneAndTurnsForwards, TestMow.testDrivenEverySquareMetreIsMown]
    Given an order "mow" with one mower 8.3 m wide, whose tightest bend is 6.6 m
    Then it mows lanes 1, 3, 5 ... to the other side of the field, then ... 6, 4, 2 back
    And at the end of a lane it turns round into the next one forwards, in one bend
    And it backs up once only: from the one series of lanes to the other, where the next lane is the one beside it
    And with a narrower mower, whose bend needs more than two lanes, it leaves out as many as it needs

  Scenario: The last lane is narrower  [TestMow.testDrivenEverySquareMetreIsMown]
    Given the grass left between the headland and the last lane is narrower than the mower
    Then the mower mows it with part of its width, and no grass is left standing

  @wanted
  Scenario: Several mowers: one staggered team  [wanted]
    Given an order "mow" with three mowers, 9 m, 9 m and 10 m wide
    When it is started
    Then they mow as one team: each a little behind the one before, and one working width to its side
    And together they mow one strip 28 m wide, less the overlaps
    And they turn together on the headland into the next strip
    And none of them touches another, also in the turn, or drives on grass that still stands

  # (as agreed for several choppers on the headland: the outer one ahead)
  @wanted
  Scenario: Several mowers on the headland  [wanted]
    Given an order "mow" with three mowers
    Then they mow the headland rounds as a team as well, the outer one ahead
    And there are as many rounds as the widest of them needs to turn in

  @wanted
  Scenario: The last strip is too narrow for all of them  [wanted]
    Given the grass left is narrower than the team together
    Then only as many mowers as are needed mow it
    And the others drive to the edge of the field, out of the way, and wait there

  # (as rigs can be put into a running order when chopping)
  @wanted
  Scenario: A mower comes later  [wanted]
    Given the team is mowing
    When the player puts one more mower into the order
    Then it drives to the field and joins the team at its next turn, at the end of it, and mows from there on

  @wanted
  Scenario: The rakes wait until everything is mown  [wanted]
    Given an order "mow" with two mowers and a rake
    When it is started
    Then the rake drives to the edge of the field and waits there, out of the mowers' way
    And it begins only when no grass stands on the field any more

  @wanted
  Scenario: Raking: straight swaths along the lanes  [wanted]
    Given the whole field is mown
    When the rake begins
    Then it rakes the headland round first and then lanes back and forth, in the same direction as the mowers' lanes
    And each lane of the rake lays all the grass of its working width into one swath
    And the swaths are straight and lie side by side, as far apart as the rake is wide
    And at least 95 percent of the grass lies in swaths at the end

  # (the same as for the mowers)
  @wanted
  Scenario: Several rakes: one staggered team as well  [wanted]
    Given an order "mow" with two rakes
    Then they rake as one team, each a little behind the one before and one working width to its side, and turn together

  @wanted
  Scenario: The end of a mowing order  [wanted]
    Given the rakes have laid all the grass into swaths, or there was no rake in the order and all is mown
    Then the mowers and rakes fold up and stand at the edge of the field
    And the order is finished, the player gets a message, and the rigs are free again
