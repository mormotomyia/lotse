Feature: A field of the map, as the crews need it
  In the lab a field is a rectangle that is given. In the game it is a polygon somewhere on the map, and what stands on it has to
  be looked up in the game's density maps. Rectangular fields, with the headland cut already or nothing cut at all (then the chopper cuts the
  headland itself, features/headland.feature).

  Scenario: A field near enough to a rectangle  [TestFieldShape.testARectangleAnywhere, TestFieldShape.testACrookedOneIsTakenSmaller, TestFieldShape.testARoundedCorner]
    Given a field turned as the land lies, its edge not quite straight and a corner rounded
    Then the crews get a rectangle whose sides lie within the field

  Scenario: A field that is none  [TestFieldShape.testWhatIsNoRectangle]
    Given a triangle, or a garden (a field with corners missing, an L, is worked in parts: field_in_parts.feature)
    Then no work is started, and it says in plain words what is wrong and by how many metres

  Scenario: What still stands  [TestFieldShape.testWhatStands, TestFieldShape.testHalfARowIsCut, TestFieldShape.testAStripLeftByItself, TestFieldShape.testTheRestInTheMiddle]
    Given a field of which the headland and some rows are cut, one of them only half
    Then the block that still stands is found by looking from each side inwards, at less than 2000 places
    And a narrow strip left standing by itself does not count

  Scenario: What may be driven on beyond its edge  [TestFieldShape.testWhatMayBeDrivenOnBeyondTheEdge]
    Given a tree 2.5 m beyond the edge of the field
    Then 2 m beyond the edge may be driven on all round, and nowhere more than 4 m

  Scenario: All of it together  [TestFieldShape.testAllOfItTogether, TestFieldWork.testAFieldOfTheMap]
    Given the field's polygon, and what stands where, on the map
    Then a crew harvests it as any field of the lab
    And the player may say himself how many rounds of the headland are cut

  Scenario: The looking is spread over many frames  [TestFieldShape.testALittleEachFrame]
    Then no frame looks at more than 150 places

  Scenario: A part of the headland stands, or nothing at all  [TestFieldShape.testTheHeadlandStillStands, TestFieldShape.testNothingStands]
    Given a field of which a part of the headland is cut, not all of it; or nothing stands at all
    Then it says so, and how wide the headland has to be

  # (the headland: features/headland.feature; agreed for the first version in orders.feature, 2026-12-14)
  Scenario: Nothing cut  [TestFieldShape.testTheHeadlandStillStands, TestFieldShape.testAllOfItTogether]
    Given the crop stands up to the edge of the field
    Then the crews get all of it, nothing cut (roundsCut 0): the chopper cuts the headland itself (team.Headland)

  # (a field is open to the outside nearly everywhere: the user, 2026-12-15)
  Scenario: Open ground round a field with nothing cut  [TestFieldShape.testOpenGroundRoundIt]
    Given nothing cut, and nothing in the way within 20 m beyond the strip all round (what the lab drives on round a field)
    Then a full one may leave the field over its edge there (openAround 20)
    But with a building, a tree or a fence there it may not: it goes round to the gate (no open ground)
    (Crop of a neighbour, water and slopes are not seen there: notes/game-assumptions.md)

  Scenario: The first row begins where the chopper is  [TestFieldShape.testItBeginsAtTheNearestCorner]
    Given a chopper near any of the four corners
    Then the first row runs from that corner along the crop, the rest of it to the right
