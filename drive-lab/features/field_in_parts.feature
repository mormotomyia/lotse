Feature: A field with corners missing is worked in parts
  An L, a field with a farm in one corner or in two, is a field like any other (the user, 2026-12-15). A crew works a rectangle.
  So such a field is cut into rectangles where its corners come in, and the crew works one after the other.

  Scenario: Cut where a corner comes in  [TestFieldParts.testAnL, TestFieldParts.testTurned, TestFieldParts.testTheUsersFields]
    Given a field in the shape of an L, as it lies on the ground, turned or not
    Then it is cut into two rectangles that together are the whole field
    And of the two ways to cut it, the one is taken whose narrower rectangle is the wider one

  Scenario: Several corners missing  [TestFieldParts.testTwoCorners, TestFieldParts.testAStep]
    Given a field with both corners of one side missing, equally deep
    Then one cut is enough: two rectangles
    And with the corners missing in steps it is cut into as few rectangles as there can be

  Scenario: What cannot be cut into rectangles  [TestFieldParts.testNotCut]
    Given a triangle, or an L of which one leg is too narrow for a crew
    Then no work is started, and it says why

  Scenario: The nearest part first  [TestFieldParts.testTheNearestFirst, TestFieldParts.testWhatIsCutAlready]
    Then the crew begins with the part nearest to the chopper on which something stands
    And when that is done it goes on with the nearest one of the others
    And what is harvested already is left out, so an order goes on after the game is loaded

  Scenario: A whole L by road  [TestFieldParts.testAWholeLByRoad]
    Given an L of maize by the road of the network, nothing cut, a chopper and two unloaders
    Then all of it is harvested into the wagons
    And between the parts the emptiest unloader stays on the field, the other one unloads
    And nobody is let go before the last part is done, and at the end they park as on any field

  Scenario: The part beside it still stands  [TestFieldParts.testWhatStandsBeside]
    When a full one leaves the first part
    Then it leaves over an edge where the other part does not lie, if there is a way there
    And no gate is put where its track would lead through the other part, nor where something is in the way

  Scenario: To their places at the next part  [TestFieldParts.testToTheirPlacesAtAPart]
    Given a part of a field whose neighbour blocks one way round it, the gate close to a corner
    Then the unloader backs into the track of the gate first, and the chopper comes after it
    And one that stands on the part that is harvested already drives there as on free ground

  Scenario: A road on the other side of the field  [TestFieldParts.testARoadBehindTheField]
    Given a part of a field whose gate is on one side, and the road from the silo comes by on the other side
    When an empty one on that road has to look for another place to join the crew
    Then it drives on to the gate first: it does not stop on the road

  Scenario: A meadow with a corner missing  [TestFieldParts.testAMeadow]
    Given grass in the shape of an L, and one mower
    Then it mows one part after the other, and folds its tools only at the end
