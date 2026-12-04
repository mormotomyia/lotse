Feature: The chopper drives sharp headland corners as a 3-point turn
  At a sharp corner the chopper drives forwards past the corner until the whole corner is harvested,
  reverses and then drives forwards into the next side. It does not drive a loop.
  Chopper: 7.5 m working width, turning circle 3.5 m, 10 km/h in the turn.
  On the first headlands it may leave the field while doing so.
  # Open question: an inner ring might manage its corner differently (the outer ring is already harvested).
  # For now every ring uses the 3-point turn.

  Background:
    Given a rectangular field of 120 m by 80 m
    And the chopper harvests the outermost headland

  Scenario: Sharp corner: forwards past the corner, reverse, forwards into the next side
    When the chopper reaches a 90 degree corner
    Then it drives forwards past the corner, reverses once and then drives forwards into the next side
    And its heading turns by no more than 135 degrees in total during the corner

  Scenario: The whole corner is harvested
    When the chopper has driven around the first corner
    Then at least 95 percent of the corner square of the headland is harvested

  Scenario: Reversing at no more than 10 km/h
    When the chopper has driven around the first corner
    Then it reversed at no more than 10 km/h

  Scenario: At most 10 m outside the field
    When the chopper has driven around the first corner
    Then it was never more than 10 m outside the field

  Scenario: A gentle bend is driven without reversing
    Given the headland bends by 30 degrees
    When the chopper drives through the bend
    Then it does not reverse
