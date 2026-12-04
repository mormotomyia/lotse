Feature: Three choppers with one unloader each on one field
  Simulated with the real field course and one HarvestTeam per chopper (the same mod code as in the game);
  only vehicle physics and the field are simulated.
  Choppers: 7.5 m working width, 12 km/h on the row, 10 km/h in the turn, turning circle 3.5 m.
  Unloaders: tractor with a 6 m turning circle.
  Every chopper first harvests its own headland ring (chopper 1 the outermost), then its land.

  Background:
    Given a field of 300 m by 100 m
    And 3 choppers with one unloader each harvest it in lands

  # The outer chopper's unloader drives behind it in the outer ring's lane; the inner chopper's unloader drives
  # beside it in the same lane. So the inner team has to stay behind the whole outer team.
  # Measured along the outer chopper's course, while the inner chopper is moving. Entering the field is not
  # simulated: the unloaders start behind their choppers and are measured once their chopper has driven 25 m.
  Scenario: On the headland the outer chopper always stays in front
    When the field has been harvested
    Then on the headland no chopper ever came closer than 25 m behind the chopper on the next outer ring
    And no chopper ever got ahead of the chopper on the next outer ring

  Scenario: The unloader never runs away from its chopper
    When the field has been harvested
    Then no unloader was ever more than 50 m away from its chopper

  # On the first headlands the unloader may leave the field, e.g. to make room at a corner.
  Scenario: Leaving the field only next to the outermost headland
    When the field has been harvested
    Then no unloader was ever more than 10 m outside the field
    And no unloader was outside the field while its chopper was harvesting a land

  Scenario: No unloader drives through standing crop
    When the field has been harvested
    Then no unloader drove through standing crop for longer than 2 seconds

  Scenario: The unloaders do not get in each other's way
    When the field has been harvested
    Then no two unloaders were ever closer than 15 m to each other

  # At a land border two choppers pass each other head-on only two rows (13.7 m) apart; an unloader in its
  # chopper's lane or in the row between them is then about 13.6 m from the other chopper. Agreed: that is fine.
  Scenario: No unloader comes close to another team's chopper
    When the field has been harvested
    Then no unloader was ever closer than 13 m to another team's chopper

  Scenario: The whole field is harvested
    When the field has been harvested
    Then at least 98 percent is harvested
