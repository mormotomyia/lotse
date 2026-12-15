Feature: Several choppers on one field, a bed each (lesson 5: driving together)
  The field is split into beds (field_pattern.feature), each chopper cuts its own. All start at the same end, each up the
  left side of its bed; the first cut between two beds: opening_cut.feature.
  Agreed before: all unloaders are one pool, whichever is free goes to the chopper that needs one next. Choppers wait for
  each other as long as needed. Nobody waits where he is in another's way.

  Two neighbours use the strip between their beds in turn: one up it, then the other one down it. As long as it is too
  narrow for both, the next one comes in only when the one before has left it.

  At each end of the field either the crews turn or the unloaders drive through on their way to the yard and back, not both:
  whoever asks first, all others of the same kind who can go along. So nobody waits for ever, and nobody waits in there
  for somebody who has to wait outside.

  Background:
    Given a field whose headland is harvested, 3 rounds of 7.5 m, a 4 m strip of grass round it and a gate to the road
    And 10 litres of maize on every square metre
    And choppers with a 7.5 m header that harvest at 10 km/h, unloaders each a Fendt 1050 with a Cargos 750

  Scenario: Two choppers, a bed each  [TestSeveralChoppers.testTwoChoppersABedEach]
    Given 120 m by 200 m of maize, 2 choppers and 4 unloaders
    Then all of it is harvested into the wagons, none beside them
    And nobody drove through standing maize, touched another, broke rule A or left the field except through the gate

  Scenario: Three choppers on a field that matters  [TestSeveralChoppers.testThreeChoppersOnABigField]
    Given 200 m by 600 m of maize, 3 choppers and 9 unloaders
    Then all of it is harvested into the wagons, none beside them
    And nobody drove through standing maize, touched another, broke rule A or left the field except through the gate

  Scenario: In the strip between two beds one after the other  [TestSeveralChoppers.testInTheStripOneAfterTheOther]
    Given the strip between two beds is narrower than three rounds
    Then the two choppers next to it are never in it at the same time

  Scenario: One pool  [TestSeveralChoppers.testOnePool]
    When an unloader is empty in the yard
    Then it goes to the chopper whose wagon is full first
    And over the whole field unloaders have worked for more than one chopper

  Scenario: The first one in the queue takes the job that is needed first  [TestCrews.testTheFirstInTheQueueTakesTheUrgentJob]
    Given an unloader whose crew does not need it yet waits, and behind it one a chopper stands and waits for
    Then they change places: the first one drives to that chopper, the one behind it to the other crew

  Scenario: Who waits before the end of the field waits straight on its lane  [TestEnds.testItWaitsStraightOnItsLane]
    Given an empty one comes along the side of the field and may not drive in where the crews turn yet
    When it would have to stop in the middle of changing over to another lane
    Then it stops a few metres earlier, still straight on its own one, and the others pass beside it

  Scenario: Who gives way while changing lanes waits straight on its lane  [TestTraffic.testWhoGivesWayWaitsBeforeItsBend]
    Given an empty one wants to cross the lane of a full one that comes against it and goes first
    Then it stops before it begins to change over, not half in the other one's lane

  Scenario: Crews turn, or the others drive through  [TestEnds.testCrewsOrTheOthers]
    Given a crew turns at the end of the field
    When a full one on its way to the yard comes there
    Then it waits before that end, and other crews that come there after it wait until it is through

  Scenario: Crews turn together  [TestEnds.testCrewsTurnTogether]
    Given all crews come to the end of the field at about the same time
    Then each turns as soon as the one whose strip it goes into has left it, without waiting for the others' whole turn

  Scenario: A wide strip has room for both  [TestEnds.testInAWideStripTheFullOneWaitsForTheTurningCrews]
    Given the strip between two beds is wide enough for a crew and the others
    When a full one in it comes to the end of the field where crews turn
    Then it waits before that end until they are through, as nobody needs it out of the strip first

  Scenario: The chopper that has done its bed is in nobody's way  [TestSeveralChoppers.testDoneItIsInNobodysWay]
    When a chopper has cut the last of its bed
    Then it reverses into its own bed and stays there, and its unloaders drive to the yard

  # (field 51 of tools/sweep_several.lua, since the next one takes over at the end of a row where there is no room to
  # change in, 2026-12-15: the one at the pipe turned off the field 4.7 m in front of the chopper standing at its bed's end)
  Scenario: Off the field at the end of a bed clear of the chopper  [TestSeveralChoppers.testOffAtTheEndOfABedClearOfTheChopper]
    Given three choppers on a field of 200 m by 300 m, seven Fendt 930 with Cargos 750, 90 s to unload, 8 % more maize than reckoned
    When a chopper has cut the last of its bed and its unloader leaves the field from there
    Then its way off keeps rule A to the chopper standing at the end of the bed, as to anyone ahead
