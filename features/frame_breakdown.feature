Feature: PerfProbe shows where the frame time goes
  At about 40 FPS a frame takes 25 ms, but AutoDrive and Courseplay together use only about 2 ms of it.
  PerfProbe splits every frame into the Lua code of the game, the Lua code of each mod, and the rest the
  engine needs (graphics, physics, loading). It notes what was going on at every stutter. The player only
  plays; no console is needed. Measuring changes nothing about how the game behaves.

  Background:
    Given the game runs with PerfProbe and the mods "FS25_AutoDrive" and "FS25_DashboardLive"

  Scenario: A frame splits into Lua time and the engine's rest
    When a frame of 25 ms runs 2 ms of the game's own Lua code and 3 ms in vehicles
    Then the frame shows 5 ms Lua and 20 ms for the engine

  Scenario: Vehicle code from a mod is booked to that mod
    Given a tractor whose update runs 1 ms of game code, 2 ms of "FS25_AutoDrive" and 0.5 ms of "FS25_DashboardLive"
    When a frame of 25 ms runs that tractor's update
    Then "FS25_AutoDrive" used 2 ms in that frame
    And "FS25_DashboardLive" used 0.5 ms in that frame
    And the game's vehicle code used 1 ms in that frame

  Scenario: The per-frame code a mod registers itself is booked to that mod
    When a frame of 25 ms runs 4 ms in the own update of "FS25_AutoDrive"
    Then "FS25_AutoDrive" used 4 ms in that frame

  Scenario: The most expensive vehicles are named with the mod they come from
    Given a tractor whose update runs 1 ms of game code, 2 ms of "FS25_AutoDrive" and 0.5 ms of "FS25_DashboardLive"
    And a parked trailer whose update runs 0.1 ms of game code
    When 10 frames of 25 ms run both updates
    Then the list of vehicles starts with the tractor at 3.5 ms per frame
    And the trailer follows at 0.1 ms per frame

  Scenario: A stutter says what took the time
    When a frame of 120 ms runs 80 ms in the own update of "FS25_DashboardLive"
    Then a stutter of 120 ms is written
    And the stutter names "FS25_DashboardLive" with 80 ms first
    And the stutter shows 40 ms for the engine

  Scenario: A stutter in which much Lua memory was freed is marked as clean-up of memory
    Given the Lua memory is at 640 MB
    When a frame of 90 ms frees 60 MB of Lua memory
    Then a stutter of 90 ms is written
    And the stutter is marked as a suspected memory clean-up

  Scenario: A stutter records the situation in the game
    Given 40 vehicles of which 6 are moving and 12 are pallets
    And 2 helpers are working
    And 350 bales and 20 logs lie in the world
    And 3 barns hold 210 animals
    And the camera is 85 m above the ground
    When a frame of 70 ms runs
    Then the stutter records 40 vehicles, 6 moving, 12 pallets, 2 helpers, 350 bales, 20 logs, 210 animals and camera height 85 m

  Scenario: Every second sums up time, memory and the cost of measuring
    Given every reading of the clock costs 1 microsecond
    And the Lua memory is at 500 MB
    When 40 frames of 25 ms each run 2 ms of the game's own Lua code and allocate 0.25 MB of Lua memory
    Then the summary of that second shows 40 frames, 25 ms per frame, 2 ms Lua and 23 ms for the engine
    And it shows 510 MB Lua memory and 10 MB per second allocated
    And it shows what the measuring itself cost per frame

  Scenario: Measuring changes nothing and is removed completely when the game ends
    When a tractor's update and the own update of "FS25_AutoDrive" run with PerfProbe
    Then they get the same arguments and return the same values as without PerfProbe
    And when the savegame is left every function is the original again

  Scenario: An error inside a mod does not confuse the measuring
    When the own update of "FS25_DashboardLive" fails with an error in one frame
    And the next frame of 25 ms runs 2 ms of the game's own Lua code
    Then the error reaches the game unchanged
    And the next frame shows 2 ms Lua and 23 ms for the engine

  Scenario: The report says whether the graphics card is the bottleneck
    Given a game log with 60 seconds below 40 FPS
    And the graphics card was busy 98 percent during those seconds
    When the report is made
    Then the report says the graphics card is the bottleneck

  Scenario: The report says when the game's main thread is the bottleneck
    Given a game log with 60 seconds below 40 FPS
    And the graphics card was busy 60 percent during those seconds
    When the report is made
    Then the report says the main thread of the game is the bottleneck

  Scenario: The report ranks the mods by time per frame
    Given a game log in which "FS25_DashboardLive" used 3 ms and "FS25_AutoDrive" 1.4 ms per frame
    When the report is made
    Then the report lists "FS25_DashboardLive" before "FS25_AutoDrive"

  Scenario: The report shows what the engine wrote around a stutter
    Given a game log with a stutter at 01:02:12.767
    And the engine wrote "FTG densityMap_fruits.gdm" at 01:02:12.800
    And the engine wrote "Saving savegame" at 01:02:30.000
    When the report is made
    Then the stutter at 01:02:12.767 shows the line "FTG densityMap_fruits.gdm"
    And it does not show the line "Saving savegame"
