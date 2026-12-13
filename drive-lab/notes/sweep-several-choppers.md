# The 60 fields of tools/sweep_several.lua, before and after crew-on-lanes (2026-12-13)

| | clean | a rule broken | stuck |
|---|---|---|---|
| before (29cda79) | 46 | 6 | 8 |
| after (8f16397) | 52 | 8 | 0 |

52 fields both get through: after takes 3.5 % longer on average (2 choppers 4.5 %, 3 choppers 2.2 %), from -16 % to +22 %.
The breaches after: 14 (two meet at the edge of the field, 1.4 m); 27 and 57 (in the yard, 1 m too close); 51 (beyond the
gate, not looked at closely); 5, 39, 54, 60 (6 to 30 cm).

One chopper alone (tests/fixture_field.lua), s until the end, before -> after:
spiral 120x130: near 1398 -> 1388, far 1394 -> 1383, left 1398 -> 1388, right 1412 -> 1400, unloading 200 s 1406 -> 1403;
bed 45x260: near 696 -> 696, far 700 -> 709, left 700 -> 709, unloading 200 s 738 -> 706;
bed 90x300, unloading 120 s: two 1805 -> 1790, three 1673 -> 1663.

Tried: the three rules that make one chopper fast (team.Alone: counts on one that waits, waits further on, sets off for
where the wagon will be full) with several crews too. 0.2 % slower than before instead of 3.5 %, but 49 clean, 4 broken, 7
stuck (18 21 33 36 45 57 59): mostly the empty one comes onto the lane ahead of the one at the pipe. Without `full` alone
these seven get through as well; that has not been run on all 60.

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

## after
```
  1: 2 choppers 120x200 gate near   6 unloaders fendt1050 20 s maize x1.08  ok 1090 s
  2: 2 choppers 150x260 gate near   5 unloaders fendt930 15 s maize x1.00  ok 1270 s
  3: 3 choppers 200x300 gate near   6 unloaders fendt1050 90 s maize x1.00  ok 1825 s
  4: 3 choppers 180x240 gate near   9 unloaders fendt930 45 s maize x0.92  ok 1135 s
  5: 2 choppers 120x320 gate near   5 unloaders fendt930 20 s maize x1.08  BREAKS  1170 s  vehicle A at t=143.3 s: gap 4.94 m < 5.00 m
  6: 3 choppers 210x420 gate near   6 unloaders fendt1050 20 s maize x1.08  ok 2425 s
  7: 2 choppers 120x200 gate left   7 unloaders fendt930 15 s maize x1.00  ok 1005 s
  8: 2 choppers 150x260 gate left   6 unloaders fendt1050 90 s maize x1.00  ok 1565 s
  9: 3 choppers 200x300 gate left   7 unloaders fendt930 45 s maize x0.92  ok 1625 s
 10: 3 choppers 180x240 gate left   6 unloaders fendt1050 20 s maize x1.08  ok 1245 s
 11: 2 choppers 120x320 gate left   7 unloaders fendt930 15 s maize x1.00  ok 1245 s
 12: 3 choppers 210x420 gate left   8 unloaders fendt930 15 s maize x1.00  ok 2270 s
 13: 2 choppers 120x200 gate far    5 unloaders fendt1050 90 s maize x0.92  ok 975 s
 14: 2 choppers 150x260 gate far    4 unloaders fendt930 45 s maize x0.92  BREAKS  1620 s  vehicle A at t=270.3 s: gap 1.44 m < 5.00 m
 15: 3 choppers 200x300 gate far    9 unloaders fendt1050 20 s maize x1.08  ok 1560 s
 16: 3 choppers 180x240 gate far    8 unloaders fendt930 15 s maize x1.00  ok 1180 s
 17: 2 choppers 120x320 gate far    5 unloaders fendt1050 90 s maize x1.00  ok 1335 s
 18: 3 choppers 210x420 gate far    6 unloaders fendt930 90 s maize x0.92  ok 2465 s
 19: 2 choppers 120x200 gate right  7 unloaders fendt1050 45 s maize x1.08  ok 1070 s
 20: 2 choppers 150x260 gate right  6 unloaders fendt1050 20 s maize x1.00  ok 1390 s
 21: 3 choppers 200x300 gate right  6 unloaders fendt930 15 s maize x1.00  ok 1700 s
 22: 3 choppers 180x240 gate right  9 unloaders fendt1050 90 s maize x1.00  ok 1345 s
 23: 2 choppers 120x320 gate right  6 unloaders fendt930 90 s maize x0.92  ok 1285 s
 24: 3 choppers 210x420 gate right  7 unloaders fendt1050 45 s maize x1.08  ok 2315 s
 25: 2 choppers 120x200 gate near   4 unloaders fendt930 20 s maize x1.00  ok 1090 s
 26: 2 choppers 150x260 gate near   7 unloaders fendt1050 15 s maize x1.00  ok 1265 s
 27: 3 choppers 200x300 gate near   8 unloaders fendt1050 90 s maize x0.92  BREAKS  1495 s  vehicle A at t=1081.1 s: gap 4.18 m < 5.00 m
 28: 3 choppers 180x240 gate near   7 unloaders fendt930 45 s maize x1.08  ok 1095 s
 29: 2 choppers 120x320 gate near   4 unloaders fendt1050 45 s maize x1.08  ok 1200 s
 30: 3 choppers 210x420 gate near   9 unloaders fendt930 20 s maize x1.00  ok 2060 s
 31: 2 choppers 120x200 gate left   6 unloaders fendt1050 15 s maize x1.00  ok 1005 s
 32: 2 choppers 150x260 gate left   5 unloaders fendt930 90 s maize x0.92  ok 1440 s
 33: 3 choppers 200x300 gate left   6 unloaders fendt1050 45 s maize x1.08  ok 1640 s
 34: 3 choppers 180x240 gate left   9 unloaders fendt1050 20 s maize x1.00  ok 1335 s
 35: 2 choppers 120x320 gate left   6 unloaders fendt930 20 s maize x1.00  ok 1245 s
 36: 3 choppers 210x420 gate left   7 unloaders fendt1050 15 s maize x0.92  ok 2410 s
 37: 2 choppers 120x200 gate far    4 unloaders fendt930 90 s maize x0.92  ok 955 s
 38: 2 choppers 150x260 gate far    6 unloaders fendt1050 45 s maize x1.08  ok 1445 s
 39: 3 choppers 200x300 gate far    7 unloaders fendt930 20 s maize x1.00  BREAKS  1510 s  vehicle G at t=370.9 s: gap 4.94 m < 5.00 m
 40: 3 choppers 180x240 gate far    6 unloaders fendt1050 20 s maize x1.00  ok 1135 s
 41: 2 choppers 120x320 gate far    7 unloaders fendt930 15 s maize x0.92  ok 1315 s
 42: 3 choppers 210x420 gate far    8 unloaders fendt930 90 s maize x1.08  ok 2185 s
 43: 2 choppers 120x200 gate right  5 unloaders fendt1050 45 s maize x1.00  ok 1025 s
 44: 2 choppers 150x260 gate right  4 unloaders fendt930 20 s maize x1.00  ok 1435 s
 45: 3 choppers 200x300 gate right  9 unloaders fendt1050 15 s maize x1.00  ok 1635 s
 46: 3 choppers 180x240 gate right  8 unloaders fendt930 15 s maize x0.92  ok 1350 s
 47: 2 choppers 120x320 gate right  5 unloaders fendt1050 90 s maize x1.08  ok 1330 s
 48: 3 choppers 210x420 gate right  6 unloaders fendt930 45 s maize x1.00  ok 2515 s
 49: 2 choppers 120x200 gate near   7 unloaders fendt930 20 s maize x1.00  ok 1090 s
 50: 2 choppers 150x260 gate near   6 unloaders fendt1050 15 s maize x0.92  ok 1270 s
 51: 3 choppers 200x300 gate near   7 unloaders fendt930 90 s maize x1.08  BREAKS  1790 s  34.0 m out of the field, 4.0 m may be driven on
 52: 3 choppers 180x240 gate near   6 unloaders fendt1050 90 s maize x1.00  ok 1175 s
 53: 2 choppers 120x320 gate near   7 unloaders fendt930 45 s maize x1.00  ok 1325 s
 54: 3 choppers 210x420 gate near   7 unloaders fendt1050 20 s maize x1.00  BREAKS  2240 s  vehicle E at t=739.9 s: gap 10.98 m < 11.05 m
 55: 2 choppers 120x200 gate left   4 unloaders fendt930 15 s maize x0.92  ok 955 s
 56: 2 choppers 150x260 gate left   7 unloaders fendt930 90 s maize x1.08  ok 1565 s
 57: 3 choppers 200x300 gate left   8 unloaders fendt1050 90 s maize x1.00  BREAKS  1655 s  vehicle A at t=464.2 s: gap 4.08 m < 5.00 m
 58: 3 choppers 180x240 gate left   7 unloaders fendt930 45 s maize x1.00  ok 1250 s
 59: 2 choppers 120x320 gate left   4 unloaders fendt1050 20 s maize x0.92  ok 1415 s
 60: 3 choppers 210x420 gate left   9 unloaders fendt930 15 s maize x1.08  BREAKS  2145 s  vehicle C at t=524.4 s: gap 10.74 m < 11.03 m

60 fields: 52 clean, 8 came through with a rule broken, 0 stuck or crashed
```
