# drive-lab: learning to drive first

Decided by the user on 2026-12-08: start anew, with driving only.

The plan is:
1. Drive forwards, backwards with a trailer, and around objects.
2. Follow a course the user draws, precisely.
3. Only then drive next to or behind another vehicle, then routing, then everything else.

Every challenge the user gives must be solved, within that challenge's own limits.

## Parts

| Path | What |
|---|---|
| `lua/sim/Vehicles.lua` | Physics only. The tractor with a one-axle trailer (articulation, jackknifing) and the chopper (rear-wheel steering, header). |
| `lua/drive/Course.lua` | The drawn course. Sections, driven forwards or backwards, meet at cusps. It is resampled, with heading and curvature, and corners can be rounded. |
| `lua/drive/Driver.lua` | Drives a course. Forwards, the reference point follows the course: the tractor's rear axle, or the chopper's front axle. Backwards with a trailer, the trailer's axle follows it, steered by the articulation. |
| `lua/Lab.lua` | One run of a challenge. It records the run, measures it against the limits, and adds the swept path of the steering held, forwards and backwards. |
| `run.lua` | Command line: `luajit drive-lab/run.lua challenge.json` prints the run as JSON. |
| `tools/serve.ps1` | Local web server (Windows PowerShell, nothing to install). It serves `web/`, runs challenges and saves them. |
| `web/index.html` | Draw a course, drive it, play it back, and see the swept path. |
| `challenges/` | The user's saved challenges. `tests/test_challenges.lua` requires every one of them to pass. |

Conventions:
- yaw = atan2(dirX, dirZ); facing +z, the left is +x; yaw grows turning left.
- A command is `{ curvature (1/m, > 0 left), speed (m/s, < 0 reverse) }`.

## Run

Tests:
```powershell
luajit drive-lab/tests/run.lua
```

Web page:
```powershell
powershell -ExecutionPolicy Bypass -File drive-lab/tools/serve.ps1
```
Then open http://localhost:8770/. In the Claude app the preview is called `drive-lab`.
