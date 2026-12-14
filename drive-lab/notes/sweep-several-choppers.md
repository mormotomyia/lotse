# The 60 fields of tools/sweep_several.lua (2026-12-13)

| | clean | a rule broken | stuck | time against before |
|---|---|---|---|---|
| before (29cda79) | 46 | 6 | 8 | |
| crew or alone, lanes (bbb03c8) | 52 | 8 | 0 | +3.5 % |
| the empty one sets off in time with several crews too (b630fd1) | 54 | 6 | 0 | -0.4 % |
| worked out a little each frame (b661c0f, 2026-12-14) | 58 | 2 | 0 | +0.2 % |
| a wagon that lasts, behind the wagon after a merge (9f91e31, 2026-12-14) | 60 | 0 | 0 | +0.2 % |

Time: on average over the 52 fields before got through as well. b630fd1 against bbb03c8, all 60: -3.3 % (-11 % to +10 %).
The breaches at b630fd1: 5, 12, 51, 60 (6 to 40 cm), 45, 57 (0.9 m; 57 in the yard, 45 not looked at).

One chopper alone (tests/fixture_field.lua), s until the end, before -> b630fd1 (the same as bbb03c8):
spiral 120x130: near 1398 -> 1388, far 1394 -> 1383, left 1398 -> 1388, right 1412 -> 1400, unloading 200 s 1406 -> 1403;
bed 45x260: near 696 -> 696, far 700 -> 709, left 700 -> 709, unloading 200 s 738 -> 706;
bed 90x300, unloading 120 s: two 1805 -> 1790, three 1673 -> 1663.

b661c0f against b630fd1, all 60: +0.6 % (-1 % to +7 %). The two breaches, 6 (10.8 m instead of 17.0 at 324 s) and 27 (7.5 m instead of 12.0 at
608 s): the one ahead turns into the gate, its wagon swings into the lane of the next one, that brakes for it only then.
The longest update of the crews without a compiler, field 45: 740 ms before; since then tests/test_no_stutter.lua counts Lua's steps
(fields 120x200 and the spiral 120x130: at most 1 million, about 5 ms, in one of the lab's frames of 50 ms).

Fields that stood still on the way, worth looking at first after a change: 13 18 21 33 36 45 54 57 59.

## The big fields (`big`)
At 6969e4d 900x300-4-near stood still from 3492 s on, 900x300-3-near broke a rule (9.4 m instead of 13.6 at 699 s). At 9f91e31:
```
600x200-3: 3 choppers 200x600 gate near   9 unloaders fendt1050 30 s maize x1.00  ok 2970 s   (beds done at 46, 47, 44 min)
600x200-4: 4 choppers 200x600 gate near  12 unloaders fendt1050 30 s maize x1.00  ok 2550 s   (beds done at 39, 39, 40, 38 min)
900x300-3-near: 3 choppers 300x900 gate near  12 unloaders fendt1050 20 s maize x1.00  ok 6375 s   (beds done at 106, 105, 97 min)
900x300-3-left: 3 choppers 300x900 gate left  12 unloaders fendt1050 60 s maize x1.00  ok 6770 s   (beds done at 100, 111, 101 min)
900x300-4-near: 4 choppers 300x900 gate near  16 unloaders fendt1050 20 s maize x1.00  ok 4965 s   (beds done at 82, 82, 80, 73 min)
900x300-4-left: 4 choppers 300x900 gate left  16 unloaders fendt1050 60 s maize x1.00  ok 5100 s   (beds done at 79, 82, 83, 81 min)

6 fields: 6 clean, 0 came through with a rule broken, 0 stuck or crashed
```
What was wrong:
- A chopper whose wagon was full right after the turn, with nobody behind it, stood in the first 2 m of the next row without one:
  no way leads behind it there, and it kept that end of the field from all the others (RowTeam:canTurn).
- The breaches, 6 and 27 too: two from two lanes into one gate. Past the merge the second one sped up, the first one's wagon
  cut the corner and came back into its way (Traffic:keptStopLine).
- One chopper alone, a bed of 120x200 with three unloaders, stood still at 578 s, at 710fa56 already: a turn to a row 80 m away
  takes 35 s, not 22, the empty one was in the lane before the crew (Alone.turnTakes).

## before
```
  1: 2 choppers 120x200 gate near   6 unloaders fendt1050 20 s maize x1.08  ok 915 s
  2: 2 choppers 150x260 gate near   5 unloaders fendt930 15 s maize x1.00  ok 1270 s
  3: 3 choppers 200x300 gate near   6 unloaders fendt1050 90 s maize x1.00  BREAKS  1530 s  vehicle C at t=267.5 s: gap 13.08 m < 13.24 m
  4: 3 choppers 180x240 gate near   9 unloaders fendt930 45 s maize x0.92  ok 1030 s
  5: 2 choppers 120x320 gate near   5 unloaders fendt930 20 s maize x1.08  ok 1195 s
  6: 3 choppers 210x420 gate near   6 unloaders fendt1050 20 s maize x1.08  ok 2280 s
  7: 2 choppers 120x200 gate left   7 unloaders fendt930 15 s maize x1.00  ok 1025 s
  8: 2 choppers 150x260 gate left   6 unloaders fendt1050 90 s maize x1.00  ok 1360 s
  9: 3 choppers 200x300 gate left   7 unloaders fendt930 45 s maize x0.92  ok 1545 s
 10: 3 choppers 180x240 gate left   6 unloaders fendt1050 20 s maize x1.08  ok 1065 s
 11: 2 choppers 120x320 gate left   7 unloaders fendt930 15 s maize x1.00  ok 1475 s
 12: 3 choppers 210x420 gate left   8 unloaders fendt930 15 s maize x1.00  STUCK since 2005 s
 13: 2 choppers 120x200 gate far    5 unloaders fendt1050 90 s maize x0.92  ok 925 s
 14: 2 choppers 150x260 gate far    4 unloaders fendt930 45 s maize x0.92  ok 1325 s
 15: 3 choppers 200x300 gate far    9 unloaders fendt1050 20 s maize x1.08  ok 1580 s
 16: 3 choppers 180x240 gate far    8 unloaders fendt930 15 s maize x1.00  STUCK since 1068 s
 17: 2 choppers 120x320 gate far    5 unloaders fendt1050 90 s maize x1.00  ok 1255 s
 18: 3 choppers 210x420 gate far    6 unloaders fendt930 90 s maize x0.92  ok 2740 s
 19: 2 choppers 120x200 gate right  7 unloaders fendt1050 45 s maize x1.08  ok 955 s
 20: 2 choppers 150x260 gate right  6 unloaders fendt1050 20 s maize x1.00  ok 1355 s
 21: 3 choppers 200x300 gate right  6 unloaders fendt930 15 s maize x1.00  ok 1725 s
 22: 3 choppers 180x240 gate right  9 unloaders fendt1050 90 s maize x1.00  STUCK since 1064 s
 23: 2 choppers 120x320 gate right  6 unloaders fendt930 90 s maize x0.92  STUCK since 1114 s
 24: 3 choppers 210x420 gate right  7 unloaders fendt1050 45 s maize x1.08  ok 2420 s
 25: 2 choppers 120x200 gate near   4 unloaders fendt930 20 s maize x1.00  ok 890 s
 26: 2 choppers 150x260 gate near   7 unloaders fendt1050 15 s maize x1.00  ok 1270 s
 27: 3 choppers 200x300 gate near   8 unloaders fendt1050 90 s maize x0.92  STUCK since 1368 s
 28: 3 choppers 180x240 gate near   7 unloaders fendt930 45 s maize x1.08  ok 1120 s
 29: 2 choppers 120x320 gate near   4 unloaders fendt1050 45 s maize x1.08  ok 1195 s
 30: 3 choppers 210x420 gate near   9 unloaders fendt930 20 s maize x1.00  ok 2370 s
 31: 2 choppers 120x200 gate left   6 unloaders fendt1050 15 s maize x1.00  ok 1025 s
 32: 2 choppers 150x260 gate left   5 unloaders fendt930 90 s maize x0.92  ok 1390 s
 33: 3 choppers 200x300 gate left   6 unloaders fendt1050 45 s maize x1.08  ok 1700 s
 34: 3 choppers 180x240 gate left   9 unloaders fendt1050 20 s maize x1.00  BREAKS  1125 s  vehicle B at t=931.8 s: gap 4.98 m < 5.00 m
 35: 2 choppers 120x320 gate left   6 unloaders fendt930 20 s maize x1.00  ok 1475 s
 36: 3 choppers 210x420 gate left   7 unloaders fendt1050 15 s maize x0.92  ok 2285 s
 37: 2 choppers 120x200 gate far    4 unloaders fendt930 90 s maize x0.92  ok 880 s
 38: 2 choppers 150x260 gate far    6 unloaders fendt1050 45 s maize x1.08  BREAKS  1490 s  vehicle A at t=1099.7 s: gap 4.98 m < 5.00 m
 39: 3 choppers 200x300 gate far    7 unloaders fendt930 20 s maize x1.00  ok 1640 s
 40: 3 choppers 180x240 gate far    6 unloaders fendt1050 20 s maize x1.00  ok 1165 s
 41: 2 choppers 120x320 gate far    7 unloaders fendt930 15 s maize x0.92  ok 1310 s
 42: 3 choppers 210x420 gate far    8 unloaders fendt930 90 s maize x1.08  BREAKS  2465 s  vehicle B at t=1951.1 s: gap 22.14 m < 22.87 m
 43: 2 choppers 120x200 gate right  5 unloaders fendt1050 45 s maize x1.00  ok 950 s
 44: 2 choppers 150x260 gate right  4 unloaders fendt930 20 s maize x1.00  ok 1365 s
 45: 3 choppers 200x300 gate right  9 unloaders fendt1050 15 s maize x1.00  BREAKS  1780 s  vehicle E at t=1701.7 s: gap 13.68 m < 13.78 m
 46: 3 choppers 180x240 gate right  8 unloaders fendt930 15 s maize x0.92  STUCK since 701 s
 47: 2 choppers 120x320 gate right  5 unloaders fendt1050 90 s maize x1.08  ok 1365 s
 48: 3 choppers 210x420 gate right  6 unloaders fendt930 45 s maize x1.00  STUCK since 2175 s
 49: 2 choppers 120x200 gate near   7 unloaders fendt930 20 s maize x1.00  ok 910 s
 50: 2 choppers 150x260 gate near   6 unloaders fendt1050 15 s maize x0.92  ok 1270 s
 51: 3 choppers 200x300 gate near   7 unloaders fendt930 90 s maize x1.08  ok 1475 s
 52: 3 choppers 180x240 gate near   6 unloaders fendt1050 90 s maize x1.00  ok 1090 s
 53: 2 choppers 120x320 gate near   7 unloaders fendt930 45 s maize x1.00  ok 1270 s
 54: 3 choppers 210x420 gate near   7 unloaders fendt1050 20 s maize x1.00  BREAKS  2070 s  vehicle A at t=830.5 s: gap -4.32 m < 13.95 m
 55: 2 choppers 120x200 gate left   4 unloaders fendt930 15 s maize x0.92  ok 965 s
 56: 2 choppers 150x260 gate left   7 unloaders fendt930 90 s maize x1.08  ok 1365 s
 57: 3 choppers 200x300 gate left   8 unloaders fendt1050 90 s maize x1.00  ok 1545 s
 58: 3 choppers 180x240 gate left   7 unloaders fendt930 45 s maize x1.00  STUCK since 1058 s
 59: 2 choppers 120x320 gate left   4 unloaders fendt1050 20 s maize x0.92  ok 1370 s
 60: 3 choppers 210x420 gate left   9 unloaders fendt930 15 s maize x1.08  ok 2355 s

60 fields: 46 clean, 6 came through with a rule broken, 8 stuck or crashed
```

## b630fd1
```
  1: 2 choppers 120x200 gate near   6 unloaders fendt1050 20 s maize x1.08  ok 1000 s
  2: 2 choppers 150x260 gate near   5 unloaders fendt930 15 s maize x1.00  ok 1270 s
  3: 3 choppers 200x300 gate near   6 unloaders fendt1050 90 s maize x1.00  ok 1650 s
  4: 3 choppers 180x240 gate near   9 unloaders fendt930 45 s maize x0.92  ok 1165 s
  5: 2 choppers 120x320 gate near   5 unloaders fendt930 20 s maize x1.08  BREAKS  1180 s  vehicle A at t=143.3 s: gap 4.94 m < 5.00 m
  6: 3 choppers 210x420 gate near   6 unloaders fendt1050 20 s maize x1.08  ok 2195 s
  7: 2 choppers 120x200 gate left   7 unloaders fendt930 15 s maize x1.00  ok 995 s
  8: 2 choppers 150x260 gate left   6 unloaders fendt1050 90 s maize x1.00  ok 1440 s
  9: 3 choppers 200x300 gate left   7 unloaders fendt930 45 s maize x0.92  ok 1625 s
 10: 3 choppers 180x240 gate left   6 unloaders fendt1050 20 s maize x1.08  ok 1150 s
 11: 2 choppers 120x320 gate left   7 unloaders fendt930 15 s maize x1.00  ok 1250 s
 12: 3 choppers 210x420 gate left   8 unloaders fendt930 15 s maize x1.00  BREAKS  2155 s  vehicle B at t=1078.0 s: gap 4.84 m < 5.00 m; vehicle B at t=1079.8 s: gap 4.84 m < 5.00 m
 13: 2 choppers 120x200 gate far    5 unloaders fendt1050 90 s maize x0.92  ok 930 s
 14: 2 choppers 150x260 gate far    4 unloaders fendt930 45 s maize x0.92  ok 1445 s
 15: 3 choppers 200x300 gate far    9 unloaders fendt1050 20 s maize x1.08  ok 1525 s
 16: 3 choppers 180x240 gate far    8 unloaders fendt930 15 s maize x1.00  ok 1085 s
 17: 2 choppers 120x320 gate far    5 unloaders fendt1050 90 s maize x1.00  ok 1280 s
 18: 3 choppers 210x420 gate far    6 unloaders fendt930 90 s maize x0.92  ok 2440 s
 19: 2 choppers 120x200 gate right  7 unloaders fendt1050 45 s maize x1.08  ok 955 s
 20: 2 choppers 150x260 gate right  6 unloaders fendt1050 20 s maize x1.00  ok 1390 s
 21: 3 choppers 200x300 gate right  6 unloaders fendt930 15 s maize x1.00  ok 1635 s
 22: 3 choppers 180x240 gate right  9 unloaders fendt1050 90 s maize x1.00  ok 1375 s
 23: 2 choppers 120x320 gate right  6 unloaders fendt930 90 s maize x0.92  ok 1285 s
 24: 3 choppers 210x420 gate right  7 unloaders fendt1050 45 s maize x1.08  ok 2220 s
 25: 2 choppers 120x200 gate near   4 unloaders fendt930 20 s maize x1.00  ok 985 s
 26: 2 choppers 150x260 gate near   7 unloaders fendt1050 15 s maize x1.00  ok 1265 s
 27: 3 choppers 200x300 gate near   8 unloaders fendt1050 90 s maize x0.92  ok 1490 s
 28: 3 choppers 180x240 gate near   7 unloaders fendt930 45 s maize x1.08  ok 1060 s
 29: 2 choppers 120x320 gate near   4 unloaders fendt1050 45 s maize x1.08  ok 1200 s
 30: 3 choppers 210x420 gate near   9 unloaders fendt930 20 s maize x1.00  ok 2015 s
 31: 2 choppers 120x200 gate left   6 unloaders fendt1050 15 s maize x1.00  ok 995 s
 32: 2 choppers 150x260 gate left   5 unloaders fendt930 90 s maize x0.92  ok 1410 s
 33: 3 choppers 200x300 gate left   6 unloaders fendt1050 45 s maize x1.08  ok 1570 s
 34: 3 choppers 180x240 gate left   9 unloaders fendt1050 20 s maize x1.00  ok 1320 s
 35: 2 choppers 120x320 gate left   6 unloaders fendt930 20 s maize x1.00  ok 1250 s
 36: 3 choppers 210x420 gate left   7 unloaders fendt1050 15 s maize x0.92  ok 2225 s
 37: 2 choppers 120x200 gate far    4 unloaders fendt930 90 s maize x0.92  ok 915 s
 38: 2 choppers 150x260 gate far    6 unloaders fendt1050 45 s maize x1.08  ok 1395 s
 39: 3 choppers 200x300 gate far    7 unloaders fendt930 20 s maize x1.00  ok 1510 s
 40: 3 choppers 180x240 gate far    6 unloaders fendt1050 20 s maize x1.00  ok 1250 s
 41: 2 choppers 120x320 gate far    7 unloaders fendt930 15 s maize x0.92  ok 1315 s
 42: 3 choppers 210x420 gate far    8 unloaders fendt930 90 s maize x1.08  ok 2150 s
 43: 2 choppers 120x200 gate right  5 unloaders fendt1050 45 s maize x1.00  ok 945 s
 44: 2 choppers 150x260 gate right  4 unloaders fendt930 20 s maize x1.00  ok 1390 s
 45: 3 choppers 200x300 gate right  9 unloaders fendt1050 15 s maize x1.00  BREAKS  1685 s  vehicle A at t=1190.7 s: gap 4.08 m < 5.00 m
 46: 3 choppers 180x240 gate right  8 unloaders fendt930 15 s maize x0.92  ok 1220 s
 47: 2 choppers 120x320 gate right  5 unloaders fendt1050 90 s maize x1.08  ok 1320 s
 48: 3 choppers 210x420 gate right  6 unloaders fendt930 45 s maize x1.00  ok 2410 s
 49: 2 choppers 120x200 gate near   7 unloaders fendt930 20 s maize x1.00  ok 995 s
 50: 2 choppers 150x260 gate near   6 unloaders fendt1050 15 s maize x0.92  ok 1270 s
 51: 3 choppers 200x300 gate near   7 unloaders fendt930 90 s maize x1.08  BREAKS  1600 s  vehicle H3 at t=1404.8 s: gap 4.60 m < 5.00 m
 52: 3 choppers 180x240 gate near   6 unloaders fendt1050 90 s maize x1.00  ok 1120 s
 53: 2 choppers 120x320 gate near   7 unloaders fendt930 45 s maize x1.00  ok 1325 s
 54: 3 choppers 210x420 gate near   7 unloaders fendt1050 20 s maize x1.00  ok 2050 s
 55: 2 choppers 120x200 gate left   4 unloaders fendt930 15 s maize x0.92  ok 895 s
 56: 2 choppers 150x260 gate left   7 unloaders fendt930 90 s maize x1.08  ok 1440 s
 57: 3 choppers 200x300 gate left   8 unloaders fendt1050 90 s maize x1.00  BREAKS  1605 s  vehicle A at t=464.2 s: gap 4.08 m < 5.00 m
 58: 3 choppers 180x240 gate left   7 unloaders fendt930 45 s maize x1.00  ok 1350 s
 59: 2 choppers 120x320 gate left   4 unloaders fendt1050 20 s maize x0.92  ok 1280 s
 60: 3 choppers 210x420 gate left   9 unloaders fendt930 15 s maize x1.08  BREAKS  2140 s  vehicle C at t=524.4 s: gap 10.74 m < 11.03 m

60 fields: 54 clean, 6 came through with a rule broken, 0 stuck or crashed
```

## b661c0f
```
  1: 2 choppers 120x200 gate near   6 unloaders fendt1050 20 s maize x1.08  ok 995 s
  2: 2 choppers 150x260 gate near   5 unloaders fendt930 15 s maize x1.00  ok 1270 s
  3: 3 choppers 200x300 gate near   6 unloaders fendt1050 90 s maize x1.00  ok 1670 s
  4: 3 choppers 180x240 gate near   9 unloaders fendt930 45 s maize x0.92  ok 1170 s
  5: 2 choppers 120x320 gate near   5 unloaders fendt930 20 s maize x1.08  ok 1190 s
  6: 3 choppers 210x420 gate near   6 unloaders fendt1050 20 s maize x1.08  BREAKS  2220 s  vehicle C at t=323.6 s: gap 10.78 m < 17.03 m
  7: 2 choppers 120x200 gate left   7 unloaders fendt930 15 s maize x1.00  ok 995 s
  8: 2 choppers 150x260 gate left   6 unloaders fendt1050 90 s maize x1.00  ok 1445 s
  9: 3 choppers 200x300 gate left   7 unloaders fendt930 45 s maize x0.92  ok 1630 s
 10: 3 choppers 180x240 gate left   6 unloaders fendt1050 20 s maize x1.08  ok 1155 s
 11: 2 choppers 120x320 gate left   7 unloaders fendt930 15 s maize x1.00  ok 1240 s
 12: 3 choppers 210x420 gate left   8 unloaders fendt930 15 s maize x1.00  ok 2160 s
 13: 2 choppers 120x200 gate far    5 unloaders fendt1050 90 s maize x0.92  ok 920 s
 14: 2 choppers 150x260 gate far    4 unloaders fendt930 45 s maize x0.92  ok 1445 s
 15: 3 choppers 200x300 gate far    9 unloaders fendt1050 20 s maize x1.08  ok 1530 s
 16: 3 choppers 180x240 gate far    8 unloaders fendt930 15 s maize x1.00  ok 1130 s
 17: 2 choppers 120x320 gate far    5 unloaders fendt1050 90 s maize x1.00  ok 1280 s
 18: 3 choppers 210x420 gate far    6 unloaders fendt930 90 s maize x0.92  ok 2475 s
 19: 2 choppers 120x200 gate right  7 unloaders fendt1050 45 s maize x1.08  ok 955 s
 20: 2 choppers 150x260 gate right  6 unloaders fendt1050 20 s maize x1.00  ok 1385 s
 21: 3 choppers 200x300 gate right  6 unloaders fendt930 15 s maize x1.00  ok 1635 s
 22: 3 choppers 180x240 gate right  9 unloaders fendt1050 90 s maize x1.00  ok 1375 s
 23: 2 choppers 120x320 gate right  6 unloaders fendt930 90 s maize x0.92  ok 1285 s
 24: 3 choppers 210x420 gate right  7 unloaders fendt1050 45 s maize x1.08  ok 2225 s
 25: 2 choppers 120x200 gate near   4 unloaders fendt930 20 s maize x1.00  ok 985 s
 26: 2 choppers 150x260 gate near   7 unloaders fendt1050 15 s maize x1.00  ok 1270 s
 27: 3 choppers 200x300 gate near   8 unloaders fendt1050 90 s maize x0.92  BREAKS  1485 s  vehicle F at t=607.9 s: gap 7.48 m < 11.98 m
 28: 3 choppers 180x240 gate near   7 unloaders fendt930 45 s maize x1.08  ok 1065 s
 29: 2 choppers 120x320 gate near   4 unloaders fendt1050 45 s maize x1.08  ok 1215 s
 30: 3 choppers 210x420 gate near   9 unloaders fendt930 20 s maize x1.00  ok 2020 s
 31: 2 choppers 120x200 gate left   6 unloaders fendt1050 15 s maize x1.00  ok 995 s
 32: 2 choppers 150x260 gate left   5 unloaders fendt930 90 s maize x0.92  ok 1420 s
 33: 3 choppers 200x300 gate left   6 unloaders fendt1050 45 s maize x1.08  ok 1585 s
 34: 3 choppers 180x240 gate left   9 unloaders fendt1050 20 s maize x1.00  ok 1320 s
 35: 2 choppers 120x320 gate left   6 unloaders fendt930 20 s maize x1.00  ok 1240 s
 36: 3 choppers 210x420 gate left   7 unloaders fendt1050 15 s maize x0.92  ok 2375 s
 37: 2 choppers 120x200 gate far    4 unloaders fendt930 90 s maize x0.92  ok 910 s
 38: 2 choppers 150x260 gate far    6 unloaders fendt1050 45 s maize x1.08  ok 1395 s
 39: 3 choppers 200x300 gate far    7 unloaders fendt930 20 s maize x1.00  ok 1520 s
 40: 3 choppers 180x240 gate far    6 unloaders fendt1050 20 s maize x1.00  ok 1290 s
 41: 2 choppers 120x320 gate far    7 unloaders fendt930 15 s maize x0.92  ok 1315 s
 42: 3 choppers 210x420 gate far    8 unloaders fendt930 90 s maize x1.08  ok 2155 s
 43: 2 choppers 120x200 gate right  5 unloaders fendt1050 45 s maize x1.00  ok 950 s
 44: 2 choppers 150x260 gate right  4 unloaders fendt930 20 s maize x1.00  ok 1485 s
 45: 3 choppers 200x300 gate right  9 unloaders fendt1050 15 s maize x1.00  ok 1680 s
 46: 3 choppers 180x240 gate right  8 unloaders fendt930 15 s maize x0.92  ok 1220 s
 47: 2 choppers 120x320 gate right  5 unloaders fendt1050 90 s maize x1.08  ok 1315 s
 48: 3 choppers 210x420 gate right  6 unloaders fendt930 45 s maize x1.00  ok 2450 s
 49: 2 choppers 120x200 gate near   7 unloaders fendt930 20 s maize x1.00  ok 995 s
 50: 2 choppers 150x260 gate near   6 unloaders fendt1050 15 s maize x0.92  ok 1270 s
 51: 3 choppers 200x300 gate near   7 unloaders fendt930 90 s maize x1.08  ok 1635 s
 52: 3 choppers 180x240 gate near   6 unloaders fendt1050 90 s maize x1.00  ok 1115 s
 53: 2 choppers 120x320 gate near   7 unloaders fendt930 45 s maize x1.00  ok 1325 s
 54: 3 choppers 210x420 gate near   7 unloaders fendt1050 20 s maize x1.00  ok 2055 s
 55: 2 choppers 120x200 gate left   4 unloaders fendt930 15 s maize x0.92  ok 895 s
 56: 2 choppers 150x260 gate left   7 unloaders fendt930 90 s maize x1.08  ok 1440 s
 57: 3 choppers 200x300 gate left   8 unloaders fendt1050 90 s maize x1.00  ok 1605 s
 58: 3 choppers 180x240 gate left   7 unloaders fendt930 45 s maize x1.00  ok 1350 s
 59: 2 choppers 120x320 gate left   4 unloaders fendt1050 20 s maize x0.92  ok 1325 s
 60: 3 choppers 210x420 gate left   9 unloaders fendt930 15 s maize x1.08  ok 2115 s

60 fields: 58 clean, 2 came through with a rule broken, 0 stuck or crashed
```

## 9f91e31
```
  1: 2 choppers 120x200 gate near   6 unloaders fendt1050 20 s maize x1.08  ok 995 s
  2: 2 choppers 150x260 gate near   5 unloaders fendt930 15 s maize x1.00  ok 1270 s
  3: 3 choppers 200x300 gate near   6 unloaders fendt1050 90 s maize x1.00  ok 1670 s
  4: 3 choppers 180x240 gate near   9 unloaders fendt930 45 s maize x0.92  ok 1170 s
  5: 2 choppers 120x320 gate near   5 unloaders fendt930 20 s maize x1.08  ok 1190 s
  6: 3 choppers 210x420 gate near   6 unloaders fendt1050 20 s maize x1.08  ok 2215 s
  7: 2 choppers 120x200 gate left   7 unloaders fendt930 15 s maize x1.00  ok 995 s
  8: 2 choppers 150x260 gate left   6 unloaders fendt1050 90 s maize x1.00  ok 1445 s
  9: 3 choppers 200x300 gate left   7 unloaders fendt930 45 s maize x0.92  ok 1630 s
 10: 3 choppers 180x240 gate left   6 unloaders fendt1050 20 s maize x1.08  ok 1155 s
 11: 2 choppers 120x320 gate left   7 unloaders fendt930 15 s maize x1.00  ok 1240 s
 12: 3 choppers 210x420 gate left   8 unloaders fendt930 15 s maize x1.00  ok 2160 s
 13: 2 choppers 120x200 gate far    5 unloaders fendt1050 90 s maize x0.92  ok 920 s
 14: 2 choppers 150x260 gate far    4 unloaders fendt930 45 s maize x0.92  ok 1445 s
 15: 3 choppers 200x300 gate far    9 unloaders fendt1050 20 s maize x1.08  ok 1530 s
 16: 3 choppers 180x240 gate far    8 unloaders fendt930 15 s maize x1.00  ok 1130 s
 17: 2 choppers 120x320 gate far    5 unloaders fendt1050 90 s maize x1.00  ok 1285 s
 18: 3 choppers 210x420 gate far    6 unloaders fendt930 90 s maize x0.92  ok 2510 s
 19: 2 choppers 120x200 gate right  7 unloaders fendt1050 45 s maize x1.08  ok 955 s
 20: 2 choppers 150x260 gate right  6 unloaders fendt1050 20 s maize x1.00  ok 1385 s
 21: 3 choppers 200x300 gate right  6 unloaders fendt930 15 s maize x1.00  ok 1635 s
 22: 3 choppers 180x240 gate right  9 unloaders fendt1050 90 s maize x1.00  ok 1375 s
 23: 2 choppers 120x320 gate right  6 unloaders fendt930 90 s maize x0.92  ok 1285 s
 24: 3 choppers 210x420 gate right  7 unloaders fendt1050 45 s maize x1.08  ok 2265 s
 25: 2 choppers 120x200 gate near   4 unloaders fendt930 20 s maize x1.00  ok 985 s
 26: 2 choppers 150x260 gate near   7 unloaders fendt1050 15 s maize x1.00  ok 1270 s
 27: 3 choppers 200x300 gate near   8 unloaders fendt1050 90 s maize x0.92  ok 1485 s
 28: 3 choppers 180x240 gate near   7 unloaders fendt930 45 s maize x1.08  ok 1065 s
 29: 2 choppers 120x320 gate near   4 unloaders fendt1050 45 s maize x1.08  ok 1215 s
 30: 3 choppers 210x420 gate near   9 unloaders fendt930 20 s maize x1.00  ok 2020 s
 31: 2 choppers 120x200 gate left   6 unloaders fendt1050 15 s maize x1.00  ok 995 s
 32: 2 choppers 150x260 gate left   5 unloaders fendt930 90 s maize x0.92  ok 1420 s
 33: 3 choppers 200x300 gate left   6 unloaders fendt1050 45 s maize x1.08  ok 1585 s
 34: 3 choppers 180x240 gate left   9 unloaders fendt1050 20 s maize x1.00  ok 1320 s
 35: 2 choppers 120x320 gate left   6 unloaders fendt930 20 s maize x1.00  ok 1240 s
 36: 3 choppers 210x420 gate left   7 unloaders fendt1050 15 s maize x0.92  ok 2275 s
 37: 2 choppers 120x200 gate far    4 unloaders fendt930 90 s maize x0.92  ok 910 s
 38: 2 choppers 150x260 gate far    6 unloaders fendt1050 45 s maize x1.08  ok 1395 s
 39: 3 choppers 200x300 gate far    7 unloaders fendt930 20 s maize x1.00  ok 1520 s
 40: 3 choppers 180x240 gate far    6 unloaders fendt1050 20 s maize x1.00  ok 1290 s
 41: 2 choppers 120x320 gate far    7 unloaders fendt930 15 s maize x0.92  ok 1315 s
 42: 3 choppers 210x420 gate far    8 unloaders fendt930 90 s maize x1.08  ok 2155 s
 43: 2 choppers 120x200 gate right  5 unloaders fendt1050 45 s maize x1.00  ok 955 s
 44: 2 choppers 150x260 gate right  4 unloaders fendt930 20 s maize x1.00  ok 1485 s
 45: 3 choppers 200x300 gate right  9 unloaders fendt1050 15 s maize x1.00  ok 1680 s
 46: 3 choppers 180x240 gate right  8 unloaders fendt930 15 s maize x0.92  ok 1225 s
 47: 2 choppers 120x320 gate right  5 unloaders fendt1050 90 s maize x1.08  ok 1315 s
 48: 3 choppers 210x420 gate right  6 unloaders fendt930 45 s maize x1.00  ok 2510 s
 49: 2 choppers 120x200 gate near   7 unloaders fendt930 20 s maize x1.00  ok 995 s
 50: 2 choppers 150x260 gate near   6 unloaders fendt1050 15 s maize x0.92  ok 1270 s
 51: 3 choppers 200x300 gate near   7 unloaders fendt930 90 s maize x1.08  ok 1635 s
 52: 3 choppers 180x240 gate near   6 unloaders fendt1050 90 s maize x1.00  ok 1115 s
 53: 2 choppers 120x320 gate near   7 unloaders fendt930 45 s maize x1.00  ok 1325 s
 54: 3 choppers 210x420 gate near   7 unloaders fendt1050 20 s maize x1.00  ok 2055 s
 55: 2 choppers 120x200 gate left   4 unloaders fendt930 15 s maize x0.92  ok 895 s
 56: 2 choppers 150x260 gate left   7 unloaders fendt930 90 s maize x1.08  ok 1440 s
 57: 3 choppers 200x300 gate left   8 unloaders fendt1050 90 s maize x1.00  ok 1605 s
 58: 3 choppers 180x240 gate left   7 unloaders fendt930 45 s maize x1.00  ok 1350 s
 59: 2 choppers 120x320 gate left   4 unloaders fendt1050 20 s maize x0.92  ok 1325 s
 60: 3 choppers 210x420 gate left   9 unloaders fendt930 15 s maize x1.08  ok 2115 s

60 fields: 60 clean, 0 came through with a rule broken, 0 stuck or crashed
```
