Feature: The fields as they lie on the ground
  The map says which fields there were when it was made. A player parts fields, puts some together, and makes new ones; the map
  knows nothing of it. The Lotse takes the fields from the ground: what hangs together is one field.

  Scenario: A field nobody has changed  [TestFieldGround.testAsTheMapHasIt, TestFieldGround.testAnyShape]
    Given a field as the map has it
    Then it has the map's number, its outline is right within a metre, and so is its size

  Scenario: A field parted into several  [TestFieldGround.testParted, TestFieldGround.testANarrowGap]
    Given field 13, parted by two strips that are no field any more
    Then there are three fields: 13a, 13b, 13c, from north to south and from west to east
    And the narrowest gap there can be, half a metre, parts a field

  Scenario: Fields put together  [TestFieldGround.testPutTogether]
    Given the fields 1, 2, 3 and 4 with the ground between them ploughed
    Then there is one field: 1+2+3+4

  Scenario: One part of a field goes to its neighbour  [TestFieldGround.testAPartGoesToTheNeighbour]
    Given field 5 parted, and one part of it ploughed together with field 6
    Then there are the fields 5 and 5+6

  Scenario: A field where the map has none  [TestFieldGround.testANewField]
    Then it is a field like the others, called N1

  Scenario: What is no field  [TestFieldGround.testSpecks, TestFieldGround.testOthersLand]
    Given some square metres left over somewhere
    Then they are none
    And a field ends where the land begins on which he may not work

  Scenario: A hut or a pole in a field  [TestFieldGround.testAHole]
    Then the field is one, with its outer edge
    And the place taken for its middle is on field ground

  Scenario: Looking at the whole map takes many frames  [TestFieldGround.testALittleEachFrame]
    Then no frame has more than its share of it
