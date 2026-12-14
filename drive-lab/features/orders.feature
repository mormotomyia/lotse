Feature: An order: a field, what is to be done there, and the vehicles for it
  Described by the user on 2026-12-14. This is how the player uses the Lotse: he makes an order, puts his rigs into it and
  starts it. The Lotse looks at each rig and finds its role, and does everything else by itself.
  Not built yet. First version: one order at a time.

  Background:
    Given the player has a field with ripe maize

  @wanted
  Scenario: A rig gets its role by what it is  [wanted]
    Given an order "harvest" for the field
    When the player puts a forage harvester into it, and a tractor with a loader wagon
    Then the forage harvester harvests
    And the tractor with the wagon takes the crop away
    And the player did not have to say so

  @wanted
  Scenario: An order without a harvester cannot start  [wanted]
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

  # Later, not in the first version:
  @wanted
  Scenario: Done with one order, on to the next  [wanted]
    Given two orders, and the same rigs are in both
    When the first one is done
    Then they drive to the field of the second one by themselves and begin there

  # OPEN (with the user):
  # - who says which silo: the order, or the Lotse finds one that takes the crop
  # - is the headland cut differently depending on how many choppers there are
  # - two auger wagons: which one stands at the edge, the bigger one or the one the player says
  # - may rigs be added to a running order or taken out of it
