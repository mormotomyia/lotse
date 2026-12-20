Feature: An order: a field, what is to be done there, and the vehicles for it
  Described by the user on 2026-12-14. This is how the player uses the Lotse: he makes an order, puts his rigs into it and
  starts it. The Lotse looks at each rig and finds its role, and does everything else by itself.
  Built: putting an order together, the two windows, the savegame (game/FS25_Lotse); the order's crew drives
  (crew_in_game.feature).
  First version (agreed with the user, 2026-12-14): one order at a time, one harvester that goes round the
  field, always tighter (field_pattern.feature), as that works reliably today. After that: several harvesters in beds, and
  one harvester that cuts several narrow beds one after the other.
  The main way (the user, 2026-12-14): the player sits in a rig and puts that one into the order. The list of all rigs is
  the second way; there each rig has a name, and a button that takes the player to it.

  Background:
    Given the player has a field with ripe maize

  Scenario: A rig gets its role by what it is  [TestOrder.testARigGetsItsRoleByWhatItIs, TestOrder.testWhatDoesNotFitHasNoRole]
    Given an order "harvest" for the field
    When the player puts a forage harvester into it, and a tractor with a loader wagon
    Then the forage harvester harvests
    And the tractor with the wagon takes the crop away
    And the player did not have to say so

  Scenario: The rig the player sits in  [TestDesk.testTheRigHeSitsIn]
    Given an order for field 12
    When the player has switched to a rig and opens the order there
    Then the Lotse shows which rig it is and what it would do in that order
    And with one press it belongs to the order

  # (the user, 2026-12-18, after the first version in the game: no suggested field. "Vorschlag: Feld 1" tells him nothing,
  #  he cannot see where field 1 is. He chooses the field himself, on the big map, as he sets a helper's target there)
  Scenario: The player chooses the field on the map  [TestDesk.testNoFieldUntilHeChoosesOne, TestDesk.testANewOrderForTheFieldHeChose, TestDesk.testWhatStandsOnTheField, TestGameWindows.testChoosingTheField]
    Given there is no order yet
    When the player opens the window in a rig
    Then no field is chosen, and none is suggested
    And a button opens the big map of the game, with all fields and their numbers, and where his rig stands
    When he clicks a field on it
    Then he is back in the window, and it shows that field: its number, what stands on it, whether it is ripe, its size
    And the work that follows from the harvester and the crop
    And with one press the order is there and the rig in it
    And when the last rig is taken out, there is no order any more; the field stays chosen

  Scenario: A place on the map that is no field for him  [TestDesk.testNoFieldThere, TestDesk.testAFieldHeMayNotWorkOn, TestDesk.testWhatTheMapSaysOfAField]
    When he clicks where there is no field, or a field he may not work on
    Then the map says so, in plain words, and he can click another one

  # (the user, 2026-12-20: fields he had parted were still shown and driven as one, fields put together as several;
  #  which fields there are: field_ground.feature)
  Scenario: A field parted while he plays  [TestDesk.testAFieldParted, TestGameWindows.testAFieldParted]
    Given an order for field 12 that is not at work yet
    When he parts the field and opens the window again
    Then the order is for the part where the place of the order lies, with that part's name and size
    And the map shows both parts, each a field he can choose
    And an order that is at work keeps the field it began with

  Scenario: The fields are still being read  [TestDesk.testWhileTheFieldsAreRead, TestGameWindows.testWhileTheFieldsAreRead]
    Given the game has just been loaded
    Then the window and the map say so for the first moments
    And the order of the savegame is there as soon as the fields are known

  # (the user, 2026-12-18: "dann kann ich das trotzdem nochmal einstellen")
  Scenario: He can change the work  [TestDesk.testTheWorkFollowsFromTheHarvester, TestDesk.testHeChangesTheWork]
    Given a field with wheat, which can be threshed or chopped
    When no harvester decides it yet (he sits in a tipper, and no harvester is in the order)
    Then he can switch between threshing and chopping
    And as soon as a harvester decides it (it is in the order, or he sits in it), only its work is offered
    And a crop that can only be chopped (or only threshed) offers only that

  Scenario: Another field before the order is at work  [TestDesk.testAnotherFieldForTheOrder]
    Given an order that is not at work yet
    Then he can choose another field on the map; the rigs stay in the order
    And while it is at work the field cannot be changed

  Scenario: All rigs in a list, each with a name  [TestDesk.testTheList, TestDesk.testANameFromAutoDrive]
    Given several rigs of the same kind
    When the player opens the list
    Then each rig has a name the player can change, and the list says which order it is in
    And a button beside it takes the player into that rig
    And a name he has given it in AutoDrive is taken over

  # (the user, 2026-12-20: on foot he did not see which order there is, nor that it was not started yet, and could not start it)
  Scenario: The order seen and started from outside  [TestDesk.testTheOrderInTheList, TestDesk.testNoOrderInTheList, TestGameWindows.testStartedOnFoot]
    Given an order that is not started yet, and the player on foot
    When he opens the list of all rigs
    Then above the rigs it shows the order: its field and work, who is in it, its silo, and that it is not started yet
    And if something is missing, the list says what, and it cannot be started
    And with one press it starts, without getting into a rig, and the list says that it runs
    And there it is ended too, asked once before as in the window of a rig
    And while it runs the list says why a rig, or the whole crew, stands
    And without an order the list says so, and how to make one

  Scenario: A rig of an order that is not started does not look as if it worked  [TestDesk.testNotStartedYet]
    Given an order that is not started yet
    Then the window of a rig in it says that it is not started yet, and what the rig is to do
    And in the list each of its rigs is "not started yet"

  Scenario: What a rig is comes from what it can do  [TestKinds]
    Then not from its make: a wagon that takes only chopped crop, one that takes grain too, one with a pipe
    And a tractor alone is none

  # (the user, 2026-12-15: bunker silos in the first version too; he compacts himself, the Lotse only tips)
  # (the user, 2026-12-15 later: only bunker silos open at both ends; one closed at one end is not wanted at all)
  Scenario: The silo  [TestPlaces.testTheNearestSiloThatTakesIt, TestDesk.testTheSilo, TestGameWindows.testChoosingTheSilo, TestGameWindows.testWhatItReadsOfTheGame]
    Then the order has the nearest silo that takes the crop and that one gets to, and the player can choose another one
    And bunker silos open for filling are among them, as well as the places that take the crop
    And a bunker silo closed at one end is not among them, however near (bunker_silo_ends.feature)
    And if some take the crop but nobody gets to any of them (no AutoDrive, no marker near), the window says why

  Scenario: A rig that cannot be used says why  [TestDesk.testARigThatCannotBeUsed, TestDeskTexts.testEveryReasonOfTheReader]
    Given the player sits in a rig the Lotse cannot drive
    Then the window says why, in plain words

  Scenario: It says why an order cannot start  [TestDesk.testWhyItCannotStart, TestDesk.testNothingToHarvestNoSiloNotHisField, TestDesk.testTheCrewsRefuse]
    Then a missing harvester, a rig that cannot be driven and why, a field with nothing ripe, no silo
    And for chopping also when nobody takes the crop away (a chopper has no tank)

  # (asked for 2026-12-15: whoever drives said why in English words, also in a German window)
  Scenario: Whoever drives says why in the player's language  [TestReasons, TestDesk.testTheCrewsReasonsInThePlayersLanguage, TestGameWindowsFit.testEveryReasonFitsItsPlace]
    Given an order the crews refuse to start, pause, let go on, replace or take one more into, or where a rig stands
    Then the window says why in the player's language, in plain words as its other texts, a rig by its name
    And every reason whoever drives can give has its words in English and German, and fits its place in the window
    And words nobody knows yet are shown as they are, never hidden

  Scenario: Pause, replace, go on in the window  [TestDesk.testPauseReplaceGoOn, TestDesk.testAfterAWhileItIsReplaced]
    Given the player sits in an unloader of an order at work
    Then he can pause it, and then have it replaced at once or let it go on

  Scenario: Whoever drives cannot let it go on, or have it replaced  [TestDesk.testGoOnOrReplaceRefused, TestOrder.testNotReplacedItKeepsItsPlace]
    Given an unloader of an order at work is paused
    When it is let go on, or replaced (pressed or after 30 seconds), and whoever drives cannot do that
    Then it stays paused and keeps its place, and the window says why
    And it is not asked again by time; pressing "Replace at once" tries once more

  # (the user, 2026-12-15: no button for it, but a line why)
  Scenario: A harvester at work says why there is nothing to press for it  [TestDesk.testAHarvesterAtWorkSaysWhy]
    Given the player sits in the harvester of an order at work
    Then there is no button for it, and a short line says that a harvester cannot be paused yet

  # (decided by the user, 2026-12-15: rigs are added to a running order; taken out of it they are not, an unloader is
  # paused instead. A harvester is not added while it runs: the first version has one harvester)
  Scenario: Rigs are added to a running order  [TestDesk.testAddedToARunningOrder, TestGameWindows.testAddedToARunningOrder]
    Given an order at work
    When the player sits in a free unloader and puts it in
    Then it belongs to the order, and whoever drives takes it on at once
    And if they cannot, the window says why and the rig stays out
    And a rig of the order is not taken out while it runs

  # (decided by the user, 2026-12-15: a running order can be ended; there would be no way out otherwise)
  Scenario: Started, stopped, done  [TestDesk.testStopAndDone, TestGameWindows.testEndingIsAskedOnce]
    Then a running order can be ended; it is as it was before it started
    And it is asked once before, in the game's own yes/no dialog ("Really end the order?"), as the key for it lies next
      to those for pause and for putting a rig in (the user, 2026-12-15); no leaves it at work
    And when the field is done the player gets a message, and the rigs are free

  Scenario: Order and names are kept with the savegame  [TestDesk.testKeptWithTheSavegame, TestDesk.testOfASavegameOnlyWhatIsStillThere, TestGameWindows.testSavedAndLoaded]
    Then both are there again when the game is loaded, without the rigs that are gone
    And an order that was at work goes on, and who was paused still is

  Scenario: The windows in the game  [TestGameWindows.testTheKeyInARigAndOnFoot, TestGameWindows.testWhatItReadsOfTheGame, TestGameWindows.testEachButtonByMouseAndByKey, TestGameWindows.testRenaming, TestGameWindows.testGettingIn, TestGameWindowNames, TestGameWindowsFit]
    Given the game's own window scripts, and the player's vehicles read from their own files
    When the player presses the Lotse's key in a rig
    Then the window of that rig opens, and on foot the list of all rigs
    And every button is pressed by the mouse and by its key: Enter, Space, Backspace, X, C, Esc
    And a rig is renamed in the game's own dialog for a name, and a button in the list takes him into that rig
    And no text is cut off and no row of buttons is wider than its window, in English and German
    And nothing of the windows has a name the game's own dialogs use

  Scenario: An order without a harvester cannot start  [TestOrder.testWithoutAHarvesterItCannotStart]
    Given an order "harvest" with two unloaders and no forage harvester or combine
    Then it cannot be started, and it says that a harvester is missing

  @wanted
  Scenario: Started, it does everything by itself  [wanted]
    Given an order "harvest" with a forage harvester and two unloaders
    When the player starts it
    Then the rigs drive to the field
    And the headland is cut first, then the rest of the field
    And the unloaders take the crop away until the field is empty

  @wanted
  Scenario: Roles beside the field  [wanted]
    Given an order "harvest" with a combine, an auger wagon and a bigger auger wagon at the edge of the field
    Then the first auger wagon takes the grain from the combine
    And the bigger one stands at the edge of the field and takes it over from the first one

  # Taking over (the user, 2026-12-14): a button that pauses a rig, not just steering. Easy, and it must not forget where it
  # was, as Courseplay does when it is stopped. Decided for unloaders. A paused harvester is put off (what the other harvesters
  # do meanwhile): its scenario below is only a proposal.
  @wanted
  Scenario: Steering alone does nothing, a button pauses the rig  [wanted]
    Given the player sits in a rig that works for an order
    When he steers without having paused it
    Then it drives on by itself
    When he presses pause
    Then it stops, he can drive it, and it still belongs to the order

  @wanted
  Scenario: The harvester goes on where the crop begins  [wanted]
    Given a paused harvester
    When the player lets it go on
    Then it goes on in the row it was in, from where the crop stands now
    And that is the same place if nothing has changed, further on if the player has harvested himself, and it drives back
      there if he has driven it away
    And only this row and the turn after it are worked out again, not the whole field

  # (the order knows it; that the next one then sets off in the field is not built yet)
  Scenario: A paused unloader is replaced at once, or after 30 seconds  [TestOrder.testAPausedUnloaderIsReplacedAfterAWhile, TestOrder.testReplacedAtOnce, TestOrder.testLetGoOnInTimeItGoesOnWhereItWas]
    Given the player pauses an unloader
    Then he can choose "replace at once", and the next one takes its place
    And if he chooses nothing, it is replaced after 30 seconds
    And let go on before that, it goes on where it was

  # What he mostly pauses for (the user, 2026-12-14): to drive a load to another silo, or to steer in the silo himself.
  # Proposed, not decided: what it does once it is let go on.
  @wanted
  Scenario: The player has driven the load away himself  [wanted]
    Given the player has paused a full unloader and driven it to another silo
    When he lets it go on
    Then empty, it drives back to the field and is the next in the queue
    And still loaded, it drives to the silo of the order first

  # The headland (agreed with the user, 2026-12-14): how wide it is comes from the rigs' turning, not from how many there are.
  @wanted
  Scenario: The headland is as wide as the rigs need to turn  [wanted]
    Given a 7.5 m header
    Then it is 3 rounds for a Fendt 1050 with a Cargos 750, and 4 with an Axion 960 or a Cargos 760

  @wanted
  Scenario: Several harvesters share the rounds of the headland  [wanted]
    Given an order with as many harvesters as rounds, or fewer
    Then the outer one drives ahead and the next one further in behind it, so that nobody is shut in
    And is there one more harvester than rounds, it waits until there is room and begins with its bed

  @wanted
  Scenario: The first round has no free side  [wanted]
    Then in the outermost round the unloader drives behind the harvester, from the second one on beside it

  @wanted
  Scenario: The field is done  [wanted]
    When the last of the crop is cut
    Then the harvester folds its header, drives off the field and stands at its edge, in nobody's way
    And unloaders with something left in them unload at the silo, and all of them stay there beside the way in, empty
    And the player gets a message, and the rigs are free for another order

  # (places to park for each rig at the end: later, decided by the user, 2026-12-14)
  # Later, not in the first version:
  @wanted
  Scenario: Done with one order, on to the next  [wanted]
    Given two orders, and the same rigs are in both
    When the first one is done
    Then they drive to the field of the second one by themselves and begin there

  # (decided by the user, 2026-12-14: later)
  @wanted
  Scenario: Another silo for one load  [wanted]
    Given a full unloader on its way
    When the player chooses another silo for it
    Then it drives there by itself with this load, and to the silo of the order again with the next one

  # OPEN (with the user):
  # - the silo, for now: the Lotse enters the nearest one that takes the crop, the player can change it in the order
  # - two auger wagons: which one stands at the edge, the bigger one or the one the player says
