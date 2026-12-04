Feature: Where does the unloader drive next to the chopper?
  To the side only where the crop is already harvested and there is room, otherwise behind the chopper in the
  lane the chopper is clearing. The chopper driver can choose the side himself.
  If the chopper circles the field clockwise, the left side becomes free.

  Background:
    Given a chopper drives straight ahead at 10 km/h
    And it has a working width of 7.5 m

  Scenario: Left side harvested: drive on the left
    Given the left side of the chopper is already harvested
    And there is still standing crop on the right
    Then the unloader drives on the left of the chopper

  Scenario: Right side harvested: drive on the right
    Given the right side of the chopper is already harvested
    And there is still standing crop on the left
    Then the unloader drives on the right of the chopper

  Scenario: Both sides free: the side that stays free while circling the field
    Given both sides of the chopper are already harvested
    And the chopper circles the field clockwise
    Then the unloader drives on the left of the chopper

  Scenario: Cutting a lane: no side free, drive behind the chopper
    Given no side has been harvested yet
    Then the unloader drives behind the chopper
    And it stays in the lane the chopper is clearing

  Scenario: Behind with a real gap, not half a metre
    Given no side has been harvested yet
    Then the gap between chopper and unloader is at least 4 m
    And the unloader's trailer stays within reach of the pipe

  Scenario: Slow chopper: the unloader closes up
    Given no side has been harvested yet
    And the chopper drives at 5 km/h
    Then the gap between chopper and unloader is smaller than at 10 km/h
    But at least 3 m

  Scenario: With the unloader behind, the chopper drives at most 10 km/h
    Given no side has been harvested yet
    And the chopper wants to drive at 15 km/h
    Then the chopper may drive at most 10 km/h

  Scenario: With the unloader at the side, the chopper may drive fast
    Given the left side of the chopper is already harvested
    And the chopper wants to drive at 20 km/h
    Then the chopper may drive at 20 km/h

  Scenario: Chopper brakes: the unloader does not run into its back
    Given no side has been harvested yet
    And the unloader drives behind the chopper at a safe distance
    When the chopper brakes to a standstill
    Then the unloader stops with a gap behind the chopper

  Scenario: Slightly offset behind, but not into the standing crop
    Given no side has been harvested yet
    And the unloader is 3 m wide
    Then it drives behind the chopper offset by at most 2.25 m

  Scenario: The chopper driver chooses the side
    Given both sides of the chopper are already harvested
    And the chopper driver wants the unloader on the right
    Then the unloader drives on the right of the chopper

  Scenario: Requested side not possible because of standing crop: behind instead of into the crop
    Given the left side of the chopper is already harvested
    And there is still standing crop on the right
    And the chopper driver wants the unloader on the right
    Then the unloader drives behind the chopper

  Scenario: The chopper driver wants it behind
    Given the left side of the chopper is already harvested
    And the chopper driver wants the unloader behind
    Then the unloader drives behind the chopper

  Scenario: Chopper reverses: the unloader makes room behind
    Given no side has been harvested yet
    When the chopper reverses
    Then the unloader also backs up and keeps its distance
