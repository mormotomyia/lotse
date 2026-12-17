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

  Scenario: To their places one after the other  [TestFieldWork.testOnlyOneDrivesAtATimeUntilAllAreAtTheirPlaces, TestApproach, TestFieldWork.testThePipeUnloadersWayIsKnownWhenTheChopperIsThere]
    Then the chopper drives first, then the one at its pipe, then the one behind it
    And a way a driver would take is found within a moment, only an awkward one is searched for
    And the next one's way is worked out while the one before drives: it sets off as soon as that one is at its place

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

  Scenario: Starting makes no stutter  [TestFieldWork.testNothingTakesLong, TestFieldWork.testNothingTakesLongTheWholeField, TestFieldAccess.testOnlyWhatLiesNearTheWays]
    Given the player's network has 10000 waypoints
    Then no frame of the crew takes more than 2 ms while everything is worked out (the user: 5 ms for the whole mod at most, 3 wanted),
      and only the junctions near the ways to the silo are
    And on a field with nothing cut too: the headland worked out, and the crew round its first corners through the maize
    And not only at the start: no frame takes more than that on the whole field with nothing cut, by road to the silo and back,
      while the unloaders' ways grow on the road and the corners of each round are worked out

  Scenario: A full wagon and no silo  [TestFieldWork.testFullWithoutASilo]
    Then the chopper stands, and it says why

  Scenario: What it does not start, and why  [TestFieldWork.testWhatItDoesNotStart]
    Given no unloader, or a field it cannot work on
    Then nobody drives, and it says why

  # (traffic.Traffic knows who drives by a course of the lab; of all others only where they are)
  Scenario: Somebody else's vehicle on the way  [TestFieldWork.testAStrangerOnTheWay, TestAhead, TestGameCrew.testTheOthersNearACrew]
    Given the player's tractor stands in an unloader's lane
    Then the unloader stands before it, the chopper waits for its wagon, and they go on when it is gone
    And in the game every other vehicle within 150 m of the crew is seen so, by its outline (also the player's compactor in a
      bunker silo: a lane is only taken when it is free of it)

  # Pause, go on, replace (the user, 2026-12-14): a paused rig stands and the player may drive it; it must not forget where it
  # was. Pausing the chopper is put off on purpose.
  Scenario: A paused unloader stands, the others go on  [TestFieldWork.testAPausedUnloaderStandsTheOthersGoOn]
    Given the unloader behind the one at the pipe is paused
    Then it is not driven any more, and the chopper harvests on with the one at its pipe
    When it is let go on as before
    Then it goes on where it was, and the field is done as without the pause

  Scenario: Let go on, it comes back to where it was  [TestFieldWork.testLetGoOnItComesBackToWhereItWas]
    Given the one at the pipe is paused, and the player drives it on a little
    Then the chopper harvests only as long as its pipe reaches the wagon, then it stands
    When it is let go on as before
    Then it drives back to where it was on its way, and they go on from where the crop stands now

  Scenario: Replaced, the next one takes its place  [TestFieldWork.testReplacedTheNextOneTakesItsPlace]
    Given the one at the pipe is paused, the player has driven it out of the lane, and it is replaced
    Then the next one takes its place at the pipe, and the crew goes on without it, through the turns too
    When it is let go on
    Then it drives off the field from where it stands, to the silo, and comes back as the next one in the queue

  Scenario: What cannot be paused or replaced  [TestFieldWork.testWhatCannotBePausedOrReplaced]
    Then the chopper cannot be paused, and says so
    And without a silo nobody can take over from a paused one: it keeps its place until it is let go on

  Scenario: Stopped  [TestFieldWork.testStopped]
    When the work is stopped
    Then nobody is driven any more, the header is lifted, and nothing can be paused

  # (the user, 2026-12-15: rigs can be put into a running order)
  Scenario: One more unloader for a crew at work  [TestFieldWork.testOneMoreJoinsTheCrewAtWork, TestFieldWork.testOneMoreBeforeTheySetOff, TestCrewsCalls.testARigPutIntoARunningOrder]
    Given a chopper and one unloader harvest, with a silo by road
    When the player puts another unloader into the order
    Then it gets work like one that came back empty: off the field, by road to the silo and back, and to the crew when it is needed
    And put in before they have set off, everything is worked out again with it
  Scenario: One more unloader that stands off the field  [TestFieldWork.testOneMoreComesByRoad, TestFieldWork.testOneMoreTooFarOff, TestFieldWork.testOneFetchedKnowsWhereTheJunctionsAre]
    Given a crew at work with a silo by road
    When the player puts in an unloader that stands beside the road between the field and the silo
    Then it drives onto the road, by road to the field as the others come back from the silo, and is the next one in the queue
    And on its way it knows where the junctions are, counted from where it stands, not from where the road begins
    But one that stands far from those roads is not fetched, and it says so

  # The table of calls the order window has for whoever drives (order.Desk on branch order-window): work.Crews
  Scenario: An order is driven through the table of calls  [TestCrewsCalls.testStartedItWorksTheField, TestCrewsCalls.testPauseGoOnReplaceStop, TestCrewsCalls.testAHelperCannotBeHired]
    Given an order with a chopper and two unloaders
    When it is started
    Then each rig says what it does: to the field, waits, works, to the silo, unloads, comes back
    And at the end the field is done and the rigs are let go
    And pause, go on, replace and stop are passed on to the crew; each rig is driven by a helper of the game, a paused one is not
    And if a helper cannot be hired, the order does not start and says why

  Scenario: What an order does not start with, and why  [TestCrewsCalls.testWhatItDoesNotStart]
    Then without a forage harvester (a combine is not driven yet), without an unloader, with a rig that does not drive itself, or
      with a bunker silo whose walls are not known or that is closed at one end, it does not start, and says why

  # (the user, 2026-12-15: more than two is usual with long ways to the silo)
  Scenario: As many unloaders as the player puts in  [TestFieldWork.testThreeUnloadersByRoad, TestFieldWork.testFourUnloadersByRoad, TestFieldWork.testThreeUnloadersWithoutASilo]
    Given a chopper and three or four unloaders on the headland
    Then the first two drive to their places
    And by road the others leave the field at once, by the silo, and wait on the way back for the crew to need one, where they are in
      nobody's way (team.Trips)
    And without a road they wait where they stand, and the crew calls one when it needs it

  # Bunker silos are in the first version, only those open at both ends (the user, 2026-12-15)
  Scenario: Which silos it reaches  [TestSilos, TestCrewsCalls.testWhichSilosItReaches]
    Given the player's AutoDrive network
    Then a silo with a marker near it may be reached, one without is not
    And a bunker silo open at both ends with a marker before one of its ends may be reached; one closed at one end is not

  # The silo's kind is known in one place only (work.Silos); team.Trips and team.Bunker drive it (bunker_silo.feature)
  Scenario: Into a bunker silo open at both ends  [TestFieldWork.testThroughABunkerSilo, TestCrewsCalls.testAnOrderWithABunkerSilo]
    Given a field by the road of the player's network, and a bunker silo open at both ends beyond the marker of his silo
    When a wagon is full
    Then it drives there by road, into the silo on its lane, tips at its rear while it drives, and out of the other end
    And it never backs in the silo, nor touches its walls, and comes back by road
    And meanwhile the window says it unloads

  Scenario: The end of an order with a bunker silo  [TestFieldWork.testTheEndOfAnOrderWithABunkerSilo]
    When the last of the crop is cut
    Then every unloader with crop in its wagon drives through the silo, tips, and drives on to a place to rest on the way back
    And then the chopper folds and drives to the edge of the field

  Scenario: Why a crew or a rig stands  [TestCrewsCalls.testWhyItStands, TestDesk.testWhyARigStands]
    Given an order at work
    When a rig cannot do what it is to (nothing takes its crop, it finds no way back), or the crew cannot go on (no way by
      road, nobody gets on, it failed)
    Then the window of that rig says why in plain words: the rig's own reason first, else the crew's

  # (decided by the user, 2026-12-14)
  Scenario: The end of an order  [TestFieldWork.testTheEndOfAnOrder, TestFieldWork.testTheEndWithoutASilo, TestCrewsCalls.testStartedItWorksTheField]
    When the last of the crop is cut
    Then every unloader leaves the field, unloads at the silo, and drives on to a place to rest nearest the silo, where it is in
      nobody's way; one that is empty on its way back already stays where it rests
    And then the chopper folds and drives to the edge of the field, along the side nearest to it, not before the gate
    And the work is done, and the rigs are let go
    But without a silo the unloaders stay where their ways end

  # (a bug found 2026-12-15: the empty one sent off the field drove in circles there; agreed end: the user, 2026-12-14)
  Scenario: An empty unloader still on the field at the end of an order  [TestCrewsCalls.testAnEmptyOneOnTheFieldAtTheEnd, TestDriver.testAWayOnFromWhereItWasFinishedIsDrivenFromItsStart]
    Given an order whose silo is an unloading trigger, or a bunker silo open at both ends
    When the last of the crop is cut while an unloader is empty and still on the field
    Then it drives off the field to the silo, with nothing to unload there, and rests by it beside the way in
    And one that has just unloaded at the silo rests there too, even though the empty one comes after it
    And the order is done, and nobody is left on the field but the chopper at its edge

  # (the headland: features/headland.feature, agreed for the first version in orders.feature, 2026-12-14; merged 2026-12-15)
  Scenario: A field with nothing cut  [TestFieldWork.testNothingCutByRoad, TestFieldWork.testTheChopperSetsOffFromALittleBesideItsPlace, TestFieldWork.testNothingCutAtAnyFrameRate, TestFieldWork.testNothingTakesLongTheWholeField, TestDriver.testTheChopperHoldsABendAsTightAsItTurnsAtAnyFrameRate, TestDriver.testOutOfABendWithNoLeadTheChopperIsOnItsLine, TestCourse.testTheHeadingWhereItIsOnABend]
    Given a field of 120 m by 130 m by a road, nothing of it cut, open ground round it
    And the chopper and one unloader standing on the track beyond the gate, the other one off the field elsewhere
    When the work is started
    Then the headland is as wide as the rigs need to turn, and the chopper cuts it itself, from the gate round and further in
    And it cuts round the corners through the maize with its header down: nothing is driven down, nothing is lost
    And at any frame rate it keeps its line out of the corners: nothing is left standing
    And before its wagon is at the pipe it stands before the maize, also where it stands a little beside its place
    And the one that stands elsewhere drives onto the road and comes by road from there, as one that comes back from the silo
    And at the end the full one leaves the field round the chopper where it stands, and the work is done

  # (the user, 2026-12-16: it always begins by the road. A field has no gate of its own: the gate is the place by the road
  # nearest to where the chopper stands, not the one with the best way by road to the silo, as the mod picked it up to now)
  # (a bug found 2026-12-16: the one for the pipe set off from further on along its way, the one fetched by road stood on the road)
  Scenario: The chopper begins by the road, where it is nearest to it  [TestFieldWork.testTheChopperBeginsWhereItStands, TestFieldWork.testThePipeUnloaderOnTheTrackOfAnotherGate]
    Given a field with nothing cut by a road
    And the chopper stands by the road, far from the middle of that side
    When the work is started
    Then the gate is the place by the road nearest to it, and it begins the headland there
    And the one for its pipe, on the track by another place of that side, comes to its own place on this gate's track

  # (beside the other sides of a field there are mostly other fields; at once: the coordinator 2026-12-16, the player waits for
  # nothing. Round a corner of the field the strip by the maize is too narrow even for the tightest bend of any of them)
  Scenario: The chopper stands on another side of the field  [TestFieldWork.testTheChopperOnAnotherSide, TestFieldWork.testThePipeUnloaderOnAnotherSide, TestReasons.testWhatIsInIt]
    Given a field with nothing cut by a road, no open ground round it
    And the chopper stands on a side of it away from the road
    When the work is started
    Then it finds no way to the side by the road, does not start, and says at once: drive the chopper there
    And so does the one for its pipe on a side away from the road: it finds no way round the field

  # (the user, 2026-12-16; how it drives round is the mod's: the gate stays the place by the road nearest to where
  # the chopper stands, as the crow flies: with open ground all round the field it can always drive there. It goes round the way
  # it faces, unless the other way round is shorter by more than turning round on the open ground costs; beyond the side by the
  # road already it does not go round the whole field. On the open ground it keeps to the middle of it (where somebody stands
  # there: beside him), clear of the maize and of the outer edge (beyond it are mostly other fields); by the gate the track
  # beyond it is open too: there the chopper may turn, and the one for its pipe backs into it, right to its place or past a
  # place a little further in on its way, pulls forward to that, and backs straight on to its place)
  Scenario: Round the field to the road over open ground  [TestFieldWork.testRoundTheFieldToTheRoad, TestFieldWork.testThePipeUnloaderComesRoundToo, TestAround, TestApproach.testARigBacksIntoATrack]
    Given a field with nothing cut by a road, open ground round it
    And the chopper stands on a side of it away from the road
    When the work is started
    Then it drives round the field over the open ground to the road, with its header up, and begins at the place by the road nearest to it
    And the unloader for its pipe, wherever it stands round the field, comes round over the open ground to its place by the gate too
    And the whole field is harvested as from the road
