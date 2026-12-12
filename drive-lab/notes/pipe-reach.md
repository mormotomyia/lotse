# When a chopper's pipe loads a wagon (read from the game files, 2026-12-12)

Read from the game's scripts (`build/gamesource/dataS/scripts/vehicles/specializations/Pipe.lua`, `Dischargeable.lua`,
`FillUnit.lua`) and the vehicles' xml/i3d; the regions are computed from them, nothing was checked in the running game.

## The rule

A wagon is loaded when all three hold; there is no separate distance rule:

1. its fill box (`exactFillRootNode`) touches the chopper's `trailerTrigger`, a fixed area that does not turn with the pipe;
2. the pipe can turn to its aim point: at most 110 deg from straight back, at 35 deg/s;
3. a straight ray from the spout (at most 20 m) hits the fill box. Other parts of a vehicle in between do not matter.

Several wagons in the trigger: the one whose aim point is nearest to the spout, full ones are skipped, chosen again
every tick.

## Numbers (m)

The trigger is the same shape on the Jaguar 990, 980 and 900: 12.9 to each side from a little ahead of the pipe's pivot
to 8.4 behind it (990), then narrowing to 3.0 at 19.6 behind it.

Cargos 750: the fill box is 1.17 to 9.99 behind the hitch.

| | 990, 900 | 980 |
|---|---|---|
| Beside, from middle to middle | up to 14 | up to 13 |
| Beside at 7 m, the aim point behind the pivot (wagon up to 25 % full) | -5.6 .. 17.0 | -6.2 .. 10.6 |
| Straight behind: the fill box's front behind the pivot, at most | 18.3 .. 19.5 | 11.9 |
| ... which leaves between the chopper's rear and the tractor's nose | 6.6 .. 7.9 | 1.3 |

## What it means for the lab

- Beside the chopper the lab has `reach = 14` (12 until it was read here).
- Behind it a reach like that is wrong: the 990's wagon is loaded with up to about 7 m between the two, the 980's hardly.
  There the test is the fill box's front (at most 18 m behind the pivot; 980: 11.5 m), and the wagon need not move
  forwards as it fills.
- Courseplay 8.1 drives behind on the first headland with a gap of 1 m.
- At a change of sides the pipe needs up to 6 s to turn over (220 deg at 35 deg/s).
