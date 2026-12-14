Feature: The game never stutters while the crews work something out (lesson 5: driving together)
  A row with its turn and a way back to the crew take long to work out: up to 740 ms in one go (measured 2026-12-14, field 45
  of tools/sweep_several.lua, without a compiler as in the game). The user's budget: 5 ms a frame for the whole mod at most.
  So it is done a little each frame, about 1 ms, one thing after the other for all crews on the field. Meanwhile everyone
  drives on by what is known; what has been worked out counts from when it is done.

  Scenario: A little each frame  [TestThinking.testALittleEachFrame, TestThinking.testOneAfterTheOther]
    Given several crews have something to work out at the same time
    Then all of them together get one frame's share each frame, whoever came first is done first

  Scenario: A chopper that stands comes first  [TestThinking.testUrgentOnesFirst]
    Given a way is being worked out for an unloader in the yard
    When a chopper stands and waits for its next row or its next wagon to be worked out
    Then that is worked out first

  Scenario: Nobody needs it any more  [TestThinking.testDropped]
    When what is being worked out has no use any more, as somebody else has joined the crew meanwhile
    Then it is dropped, and worked out anew as things are now

  Scenario: Who goes first in a turn is found without trying everything  [TestTurnOrder.testTheSameOrderAsLookingAtEverything, TestTurnOrder.testItDoesNotLookAtEverything]
    Given the ways of a chopper and two unloaders through a turn
    Then the order is the same one as if every combination of places had been tried
    And where nobody is in another's way only a small part of them is looked at
