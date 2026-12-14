Feature: The link to the game: the lab's decisions drive a real vehicle
  All driving is decided in drive-lab/lua and tried out in the simulation. The mod (game/FS25_Lotse) takes these files
  as they are into the game, reads a real vehicle as they need it, and has a helper of the game drive it along a given
  course. No user interface, no harvest and no field yet.
  The user does not test in the game, so the build finds the errors.

  Scenario: Every module of the lab runs in the game's Lua  [TestGameLoader.testEveryModuleLoads, TestGameLoader.testNothingInTheSourcesTheGameDoesNotKnow, TestGameLua]
    Given the game's Lua has no require, no files, no clock and nothing of LuaJIT
    Then every module the mod runs loads there, and none uses what the game does not have

  Scenario: The lab and the mod use the same files  [TestGameLoader.testTheSourceIsTakenAsItIs, TestGameLoader.testALineInAnErrorIsTheLineInTheLab, TestGameLoader.testWhatTheLabOnlyNeedsStaysThere]
    When the mod is built
    Then each module is the lab's file, unchanged, with one line of the build before and after it
    And a line number in the game's log is the line in the lab's file

  # (the game's program has no coroutines at all, found 2026-12-14: what the lab shares among many frames comes in one)
  Scenario: Nobody in the game can pause work and go on with it later  [TestGameLoader.testAJobRunsToItsEndAtOnce, TestGameLoader.testAnErrorInAJobComesBackAsResumeGivesIt, TestGameLoader.testTheRealOneIsTakenWhenTheGameHasIt]
    Given a planner that works a little each frame in the lab
    When it runs in the game
    Then it gives the same result, but all in the frame in which it starts

  Scenario: A planner finds the same way in the game's Lua  [TestGameLoader.testAPlannerFindsTheSameWay]
    Given a rig and an obstacle on its way
    Then the way found in the game's Lua is the one found in the lab

