# Findings from the code (not yet measured)

Examined: AutoDrive 3.0.1.4 and Courseplay 8.1.0.3, as they are in the local mod folder.
Everything here is derived from reading the code. The measurement is meant to show what really matters in the game.

## Courseplay

**Path finding (turns, approach to the field, unloaders) is spread over frames, but with a large budget per vehicle.**

- `scripts/pathfinder/HybridAStar.lua:629-637`: The loop stops after `yieldAfter` iterations
  **or** after 20 ms and continues in the next frame (`PathfinderController:update` calls `resume()` for this).
- `yieldAfter` is 100 (`PathfinderUtil.lua:424/426`), the maximum is 40 000 iterations (`HybridAStar.lua:491`).
  A search can therefore take up to 400 frames, i.e. several seconds.
- During this time the vehicle stands still (`PathfinderController:getDriveData` returns speed 0).
- Every vehicle that is currently searching may use up to 20 ms per frame. With 3 vehicles that is up to 60 ms,
  enough for an FPS drop from 60 to below 15.
- The expensive part per iteration is probably: the collision check per node (`PathfinderConstraints:isValidNode`,
  `PathfinderCollisionDetector:findCollidingShapes` with `overlapBox`) and Dubins/Reeds-Shepp per successor
  (`HybridAStar.lua:687`).
- `initRun` (check of a direct path before the actual search) runs without interruption.
- The comment "GIANTS removed coroutines" (`HybridAStar.lua:33-49`) does not matter for spreading the work over frames:
  the interruption is now built by hand (return value `done = false`).

## AutoDrive

**Path finding off the road network runs for only one vehicle at a time.**

- `scripts/Manager/Scheduler.lua`: `ADScheduler` holds a queue. Every 3 s (`UPDATE_TIME = 3000`)
  exactly one vehicle is activated, in turn. All others pause (`addDelayTimer(5000)`).
- If a vehicle joins while another one is already searching, it first waits 5 s.
- Computing steps per frame: 2-8 (`MIN/MAX_STEPS_PER_FRAME`), times 20 with the new pathfinder (`PathFinderModule.lua:911`).
  The number is lowered when the current FPS are below the average.
  On a computer that is already slow, it therefore stays at the minimum.
- Consequence: The waiting time grows linearly with the number of vehicles that need a path at the same time. At the same time,
  it costs little per frame. That fits "ultra slow, but does not stutter".
- Correction of an earlier guess: `PathFinderModule.MAX_PATHFINDER_STEPS_PER_FRAME = 2` (line 63) is
  apparently not used anywhere. The scheduler is what matters.

**Road network routing runs in one go.**

- `scripts/PathCalculation.lua` (`ADPathCalculator:GetPath`): search in the waypoint network within one frame,
  `MAX_ITERATIONS = 10 000 000`. On large networks this is a possible single stutter when setting off. Needs to be measured.

## What the measurement should clarify

1. How many ms per frame does a Courseplay path search really cost, and how long does it take? (`P` lines, class `HybridAStar*`)
2. Which part of it is collision checking? (`ppDetail`, then `PathfinderConstraints.isValidNode` vs. `HybridAStar.run`)
3. How long do AutoDrive vehicles wait in the queue, compared to the pure computing time? (`P` lines, column `Warte-Frames` (wait frames))
4. Are there stutters caused by `ADPathCalculator.GetPath`? (`S` lines)
5. Base load without path finding: what do AutoDrive and Courseplay cost per frame when vehicles just drive?
