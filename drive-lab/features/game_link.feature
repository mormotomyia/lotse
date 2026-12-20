Feature: The link to the game: the lab's decisions drive a real vehicle
  All driving is decided in drive-lab/lua and tried out in the simulation. The mod (game/FS25_Lotse) takes these files
  as they are into the game, reads a real vehicle as they need it, and has a helper of the game drive it along a given
  course. No user interface, no harvest and no field yet.
  The user does not test in the game, so the build finds the errors: it runs the mod with the scripts the game ships
  for modders (tests/test_game_code.lua, tools/build-lotse.ps1), with the files of real vehicles.

  Scenario: Every module of the lab runs in the game's Lua  [TestGameLoader.testEveryModuleLoads, TestGameLoader.testNothingInTheSourcesTheGameDoesNotKnow, TestGameLua]
    Given the game's Lua has no require, no files, no clock and nothing of LuaJIT
    Then every module the mod runs loads there, and none uses what the game does not have

  Scenario: The lab and the mod use the same files  [TestGameLoader.testTheSourceIsTakenAsItIs, TestGameLoader.testALineInAnErrorIsTheLineInTheLab, TestGameLoader.testWhatTheLabOnlyNeedsStaysThere]
    When the mod is built
    Then each module is the lab's file with one line of the build before and after it, and only the functions that
      wait for the next frame are written anew
    And a line number in the game's log is the line in the lab's file

  # (the game's program has no coroutines at all, found 2026-12-14)
  Scenario: What waits goes on where it was, without coroutines  [TestGameConvert.testLocalsLoopsAndBranches, TestGameConvert.testCallsWithinExpressions, TestGameConvert.testClosuresShareTheirVariables, TestGameConvert.testTheSameNameTwice, TestGameConvert.testAParameterAnArgumentAndWhatComesBack, TestGameConvert.testAnIteratorGoesOn, TestGameConvert.testACoroutineWithinOne, TestGameConvert.testAnyProgram, TestGameLoader.testAJobThatNeverWaitsRunsToItsEnd, TestGameLoader.testAnErrorInAJobComesBackAsResumeGivesIt]
    Given work that the lab shares among many frames with coroutines
    When the build has converted what may be under way while it waits
    Then it waits at the same places, and what it hands out, gets and returns is the same
    And what does not wait stays letter by letter as it is  # TestGameConvert.testWhatDoesNotWaitStaysLetterByLetter

  Scenario: In Luau itself  [TestGameLuau]
    Given the official Luau, the Lua the game runs
    Then every module of the mod loads there, a plan is the same as in the lab, and so is what any program hands out

  Scenario: An error names the line of the lab's file  [TestGameConvert.testAnErrorKeepsItsLine, TestGameLoader.testALineInAnErrorIsTheLineInTheLab]
    When converted code goes wrong
    Then the message names the file and the line in the lab

  Scenario: What the converter cannot do stops the build  [TestGameConvert.testWhatItCannotDoIsAnError, TestGameConvert.testWaitingThroughSomethingUnconvertedIsNoticed]
    Given something in a function that waits that the converter does not know
    Then there is no mod, and the message names file and line
    And work that waits through a function nobody converted is an error when it does, it never goes on wrongly

  Scenario: A planner finds the same way in the game's Lua  [TestGameLoader.testAPlannerFindsTheSameWay]
    Given a rig and an obstacle on its way
    Then the way found in the game's Lua is the one found in the lab

  Scenario: A tractor with its trailer, described from the game  [TestGameVehicle.testATractorWithATrailer, TestGameVehicle.testATractorAlone, TestGameVehicle.testAFrontWeightMakesItLonger, TestGameVehicle.testACasteringAxleDoesNotHoldTheTrailer]
    Given a tractor of the game pulling a trailer
    Then its wheelbase, turning radius, hitch, joint and size are read from it, and the trailer's axles, those that
      steer with their angle, and where it is filled

  Scenario: The user's own vehicles, read from their files  [TestGameRealVehicles.testTheUsersTractorAndWagon, TestGameRealVehicles.testOtherTractorsOfTheUser]
    Given the files of the Fendt 1050, the Fendt 930 and the Claas Cargos 750
    When the game's own code works out their steering and the mod reads them
    Then the numbers are the ones read from the files by hand for the lab

  Scenario: A chopper with its header  [TestGameVehicle.testAChopper]
    Then its header is what it cuts wide, and as far ahead of the front axle as in the game

  Scenario: A chopper steers with its rear wheels  [TestGameRealVehicles.testChoppers, TestGameDrives.testAChopperWithRearWheelSteering]
    Given a Claas Jaguar 990 on tracks and a Fendt Katana from the game's files
    Then the point that follows the course is the axle that does not steer
    And the Jaguar drives a course forwards and backwards as exactly as a chopper in the lab

  Scenario: The wheels turn it as much as asked for  [TestGameRealVehicles.testTheWheelsTurnItAsAskedFor]
    Given the game turns the inner and the outer wheel each at its own speed
    When the driver asks for a curvature
    Then the steering wheel is turned as far as all steered wheels together need for it

  Scenario: Where it is, every frame  [TestGameVehicle.testWhereItIs, TestGameVehicle.testAnotherTrailerIsNoticed]
    Then place, heading and speed of the vehicle and of its trailer are read every frame, without making garbage

  Scenario: As seen from a field  [TestGameVehicle.testAsSeenFromAField]
    Given a field that lies somewhere on the map, turned as the land lies
    Then each vehicle's place and heading are read as seen from there, as the modules need them

  Scenario: A planner plans with the real vehicle's numbers  [TestGameVehicle.testAnotherOneLikeIt, TestPlanner.testAVehicleByItsNumbers]
    Given a tractor and a trailer the lab has no name for
    Then every way is planned with what was read from them

  Scenario: A vehicle it cannot drive is left alone, and it says why  [TestGameVehicle.testWhatItCannotDrive, TestGameVehicle.testAPartThatSwingsWithoutWheelsIsNoDrawbar]
    Given a vehicle that bends in the middle, or with its seat turned round, or with two trailers, or with a trailer
      on a turntable, or a harvester with a trailer
    Then no drive is started

  Scenario: Steering wheel and pedals  [TestGameControls]
    Then the wheels turn no faster than a helper of the game turns them, and no further than they go
    And speed, reverse and standing still are given to the game as its own helper gives them

  Scenario: The mod loads without an error  [TestGameMod]
    When the game loads the mod as its description says
    Then nothing is missing, the log has no warning, and all of the game that the mod names exists

  Scenario: A helper drives a course  [TestGameDrives.testTheUsersRigAlongACourse, TestGameDrives.testTheDevelopersCommands]
    Given the Fendt 1050 with the Cargos 750 and a course with a bend to each side and a way backwards
    When a helper is sent along it
    Then the game starts the engine and pays him
    And the tractor keeps to the course as exactly as in the lab, backwards the trailer does
    And at the end it stands, and the helper is gone

  Scenario: The player sends the helper away  [TestGameDrives.testDismissed]
    Then the vehicle brakes and stands

  Scenario: It does not get on  [TestGameDrives.testBlocked, TestGameDrives.testAToolThatDoesNotFold, TestGameDrives.testTheTrailerIsUnhitchedOnTheWay]
    Given it is held up for 10 s, or a tool does not get ready, or its trailer is taken away
    Then the helper gives up, with the game's message

  Scenario: What it does not start, and why  [TestGameDrives.testWhatItDoesNotStart, TestGameMod.testTheGamesMenuDoesNotOfferItWithoutACourse]
    Given a course that begins somewhere else or is empty, no helper left, or a player who does not host the game
    Then no drive is started, and it says why

  Scenario: AutoDrive's road network, read from the running AutoDrive  [TestGameNetwork]
    Given AutoDrive holds the player's network in memory
    Then the mod reads its waypoints and markers as the lab reads AutoDrive's file, and finds the silo by its marker
    And without AutoDrive it says so

  Scenario: An order's crew drives real vehicles through the game's helpers  [TestGameCrew]
    Given a Claas Jaguar 990 and the user's Fendt 1050 with his Cargos 750 on the headland of a field, in an order
    When the order is started through Lotse.crews
    Then a helper of the game is hired for each, the crew decides each frame, and each helper steers and drives its vehicle
    And they drive to their places and the chopper harvests
    And the player sends a helper away: that rig is paused in its order; stopped, every helper goes
    # (header, pipe and wagon, and the field, are put in place in the check: the game's scripts for them are not in its zip)

  # (a bug the user found 2026-12-20: "somebody else uses the vehicle", and it was himself. He starts the order from a rig's window)
  Scenario: The player sits in a rig of the order  [TestGameCrew.testThePlayerSitsInARigOfTheOrder, TestGameDrives.testThePlayerSitsInIt]
    Given the player sits in one of the rigs of an order
    When he starts the order, or lets the rig go on after a pause
    Then a helper of the game drives it, and the player stays in it
    And only where another player sits in a rig the order does not start, and it says that somebody else uses it
