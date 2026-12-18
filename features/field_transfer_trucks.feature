Feature: Auger wagons empty into trucks parked at the field
  Instead of driving every load to the silo, an unloader with an auger wagon empties into a truck that stands
  parked at the field. A truck is a lorry or a tractor with a trailer. The player only parks the trucks; nothing
  has to be selected in a menu. Requested by the user on 2026-12-07: Courseplay can do this, but its pathfinder
  costs too much frame time, and AutoDrive cannot choose a vehicle as its target at all.
  Traffic rules stay as in field_traffic.feature: every place an auger wagon or a truck needs is reserved
  centrally; there are no extra waiting or yield rules for trucks.
  Open decisions are marked "DECIDE" in a comment above the scenario.

  Background:
    Given a field of 600 m by 200 m with a road around it 5 m from the edge
    And a combine harvests it
    And an unloader with an auger wagon
    And 2 trucks parked on the strip between the field and the road
    And a silo 2000 m away

  # Finding the trucks ------------------------------------------------------------------------------------------

  # DECIDE: 20 m is Courseplay's distance. Is that right, or only trucks on the strip and on the field?
  @pending
  Scenario: Parked trucks at the field are found without selecting them
    Given a truck parked 15 m from the field edge
    And a truck parked 40 m from the field edge
    When the harvest starts
    Then the truck 15 m from the field is a transfer truck of this field
    And the truck 40 m from the field is not

  @pending
  Scenario: A truck with a driver is not a transfer truck
    Given a truck parked at the field edge that is being driven by the player or a helper
    When the harvest starts
    Then it is not a transfer truck

  # Emptying the auger wagon -----------------------------------------------------------------------------------

  @pending
  Scenario: A full auger wagon empties into a truck, not at the silo
    When the auger wagon is full
    Then it drives to a transfer truck that still has room
    And it does not leave the field and the strip
    And it empties into the truck's trailer with its pipe

  @pending
  Scenario: The nearest truck with room is good enough
    Given truck T1 is 100 m away and has room for the whole load
    And truck T2 is 400 m away and empty
    When the auger wagon is full
    Then it drives to T1

  @pending
  Scenario: Never two auger wagons at one truck
    Given 2 auger wagons are full at the same time
    And only truck T1 has room
    When both look for a truck
    Then only one of them reserves T1
    And the other one waits outside the space T1 needs for unloading

  @pending
  Scenario: The rest of the load goes into the next truck
    Given truck T1 has room for half of the load
    And truck T2 is empty
    When the auger wagon has emptied into T1 until T1 is full
    Then it drives on to T2 with the rest

  @pending
  Scenario: Emptying does not block the road
    When the auger wagon empties into a truck
    Then neither the auger wagon nor the truck stand on the road

  # Taking full trucks away ------------------------------------------------------------------------------------

  # DECIDE: does Lotse drive the full truck to the silo, or does the player do that (or AutoDrive)?
  @pending
  Scenario: A full truck goes to the silo and comes back to its place
    When a transfer truck is full
    Then it drives to the silo on the road
    And after unloading it drives back to the place where it was parked
    And on its way back it is not a transfer truck until it stands there again

  # DECIDE: when no truck has room, does the auger wagon wait, or does it drive to the silo itself?
  @pending
  Scenario: No truck has room
    Given all transfer trucks are full or on their way to the silo
    When the auger wagon is full
    Then it waits beside the nearest truck place, off the road
    And it empties as soon as a truck is back and has room

  # Frame time -------------------------------------------------------------------------------------------------
  # This is the reason for the feature: in Courseplay each search for a way costs a lot of frame time.

  @pending
  Scenario: Choosing a truck costs no frame time
    Given 4 transfer trucks at the field
    When a full auger wagon chooses a truck
    Then choosing takes less than 1 millisecond
    And the way to the truck is planned once per trip, not every frame
