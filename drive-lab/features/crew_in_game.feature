Feature: A chopper and its unloaders on a real field, from where they stand to the end
  The lab puts its vehicles where their ways begin, knows the field, and lets the pipe and the header do what they should. In the
  game they stand somewhere on the headland, header and pipe take their time, and other vehicles are about. work.FieldWork puts the
  lab's modules together for that and feeds them each frame; here it is tried out with simulated vehicles, in the mod it drives the real
  ones (game_link.feature).
  First version: one chopper with a header it does not fold on the field, one or two unloaders, a rectangular field with its headland cut.

  Scenario: A whole field  [TestFieldWork.testAWholeField, TestFieldWork.testOneUnloader]
    Given a chopper and one or two unloaders somewhere on the headland
    When the work is started
    Then each drives to where it begins, and they harvest until nothing stands any more
    And all of it lands in the wagons, nobody touches another or drives through the crop

  Scenario: To their places one after the other  [TestFieldWork.testOnlyOneDrivesAtATimeUntilAllAreAtTheirPlaces, TestApproach]
    Then the chopper drives first, then the one at its pipe, then the one behind it
    And a way a driver would take is found within a moment, only an awkward one is searched for

  Scenario: The header goes down before the crop and up in the turn  [TestFieldWork.testTheHeader]
    Given the header takes 2 s down
    Then the chopper does not drive into the crop before it is down

  Scenario: The pipe has lost the wagon  [TestFieldWork.testThePipeMissesTheWagon]
    Given the game says that the pipe is over no wagon
    Then the chopper stands until it is over one again, and nothing lands on the ground

  Scenario: More stands than reckoned  [TestFieldWork.testHowMuchReallyStands]
    Given the game's files say 10 l per m^2, and 16 come off the field
    Then after some rows it reckons with what really came

  Scenario: By road to the silo and back  [TestFieldWork.testToTheSiloAndBack, TestFieldWork.testTheTriggerIsRightAtTheMarker, TestUnloading]
    Given the player's AutoDrive network and the marker of his silo
    When a wagon is full
    Then it drives there by road, unloads where the trigger takes its load, before the marker or at it, and comes back

  Scenario: The silo takes nothing  [TestFieldWork.testTheSiloTakesNothing]
    Given it is full, or the marker is not where one unloads
    Then the unloader stands there and says so

  Scenario: Starting makes no stutter  [TestFieldWork.testNothingTakesLong, TestFieldAccess.testOnlyWhatLiesNearTheWays]
    Given the player's network has 10000 waypoints
    Then no frame takes more than 5 ms while everything is worked out, and only the junctions near the ways to the silo are

  Scenario: A full wagon and no silo  [TestFieldWork.testFullWithoutASilo]
    Then the chopper stands, and it says why

  Scenario: What it does not start, and why  [TestFieldWork.testWhatItDoesNotStart]
    Given no unloader, or a field it cannot work on
    Then nobody drives, and it says why

  # (traffic.Traffic knows who drives by a course of the lab; of all others only where they are)
  Scenario: Somebody else's vehicle on the way  [TestFieldWork.testAStrangerOnTheWay, TestAhead]
    Given the player's tractor stands in an unloader's lane
    Then the unloader stands before it, the chopper waits for its wagon, and they go on when it is gone
