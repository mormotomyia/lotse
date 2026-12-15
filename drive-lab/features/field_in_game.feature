Feature: A field of the map, as the crews need it
  In the lab a field is a rectangle that is given. In the game it is a polygon somewhere on the map, and what stands on it has to
  be looked up in the game's density maps. First version: rectangular fields with the headland cut already; the cutting of the
  headland comes in where this says that it stands (work.FieldShape.headland).

  Scenario: A field near enough to a rectangle  [TestFieldShape.testARectangleAnywhere, TestFieldShape.testACrookedOneIsTakenSmaller, TestFieldShape.testARoundedCorner]
    Given a field turned as the land lies, its edge not quite straight and a corner rounded
    Then the crews get a rectangle whose sides lie within the field

  Scenario: A field that is none  [TestFieldShape.testWhatIsNoRectangle]
    Given a field in the shape of an L, a triangle, or a garden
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

  Scenario: The headland still stands  [TestFieldShape.testTheHeadlandStillStands, TestFieldShape.testNothingStands]
    Given the crop stands up to the edge, or nothing stands at all
    Then it says so, and how wide the headland has to be

  Scenario: The first row begins where the chopper is  [TestFieldShape.testItBeginsAtTheNearestCorner]
    Given a chopper near any of the four corners
    Then the first row runs from that corner along the crop, the rest of it to the right
