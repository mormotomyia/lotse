-- Unit tests for tools/fps_report.lua (the behaviour is in features/frame_breakdown.feature).
local lu = require("luaunit")

local R = dofile(ROOT .. "/tools/fps_report.lua")

local function F(clock, fps, lua)
    local frame = 1000 / fps
    return string.format("2026-12-12 %s [PerfProbe] F;1.0;default;%d;%.1f;%.2f;%.2f;%.2f;%.2f;0.010;640;12.0;11.0;0;0;0;mission;game:other=1.00",
            clock, math.floor(fps), fps, frame, frame, lua or 5, frame - (lua or 5))
end

TestFpsReport = {}

function TestFpsReport:testGpuCsvWithHeaderAndBlankLines()
    local csv = "timestamp, utilization.gpu [%], utilization.memory [%], memory.used [MiB], memory.total [MiB]\n"
            .. "2026/12/12 01:12:51.162, 97, 40, 11800, 12282, 2700, 250.0, 65, P0, 0x0\n\n"
            .. "2026/12/12 01:12:51.662, 99 %, 41, 11900, 12282, 2700, 250.0, 65, P0, 0x0\r\n"
    local s = R.parseGpu({ csv })
    lu.assertEquals(#s, 2)
    lu.assertEquals(s[1].util, 97)
    lu.assertEquals(s[2].util, 99)
    lu.assertEquals(s[2].memUsed, 11900)
    lu.assertEquals(s[2].memTotal, 12282)
end

function TestFpsReport:testOnlyTheLastGameStartCounts()
    local log = table.concat({
        F("01:00:01.000", 20),
        "2026-12-12 01:05:00.000 [PerfProbe] I;start;version=0.2.0",
        F("01:05:01.000", 60),
    }, "\n")
    local a = R.build(log, {})
    lu.assertEquals(#a.seconds, 1)
    lu.assertEquals(a.seconds[1].fps, 60)
end

function TestFpsReport:testOldLogWithoutBreakdownUsesTheSecondsOfPerfProbe()
    local f = assert(io.open(ROOT .. "/tests/fixtures/perfprobe_log.txt", "rb"))
    local text = f:read("*a")
    f:close()
    local a = R.build(text, {})
    lu.assertTrue(#a.seconds > 0)
    lu.assertNil(a.seconds[1].lua)
    local html = R.render(a)
    lu.assertStrContains(html, "Wohin die Bildzeit geht")
end

function TestFpsReport:testPausedSecondsOfOldLogsAreLeftOut()
    local log = table.concat({
        "2026-12-12 01:00:01.000 [PerfProbe] W;1.0;default;30;30.0;33.3;40.0;5;0;0.5;1.0;0.1;0.2;0;3;0;0;1.000;0",
        "2026-12-12 01:00:02.000 [PerfProbe] W;2.0;default;60;60.0;16.7;20.0;0;0;0.0;0.0;0.0;0.0;0;3;0;0;1.000;1",
    }, "\n")
    local a = R.build(log, {})
    lu.assertEquals(#a.seconds, 1)
    lu.assertEquals(a.verdict.lowSeconds, 1)
end

function TestFpsReport:testTotalsOfASegmentAreNotCountedTwice()
    local log = table.concat({
        F("01:00:01.000", 45),
        "2026-12-12 01:01:00.000 [PerfProbe] U;header;default;periodic;segmentSec=60.0;frames=100",
        "2026-12-12 01:01:00.000 [PerfProbe] U;default;mod:FS25_A;100.00;1.000;3.00;100",
        "2026-12-12 01:02:00.000 [PerfProbe] U;header;default;exit;segmentSec=120.0;frames=200",
        "2026-12-12 01:02:00.000 [PerfProbe] U;default;mod:FS25_A;300.00;1.500;3.00;200",
        "2026-12-12 01:02:00.000 [PerfProbe] U;header;hof;exit;segmentSec=10.0;frames=200",
        "2026-12-12 01:02:00.000 [PerfProbe] U;hof;mod:FS25_A;100.00;0.500;3.00;200",
    }, "\n")
    local a = R.build(log, {})
    lu.assertEquals(#a.mods, 1)
    lu.assertAlmostEquals(a.mods[1].msPerFrame, 400 / 400, 1e-9)
end

function TestFpsReport:testNamesAreEscapedInTheReport()
    local log = table.concat({
        F("01:00:01.000", 45),
        "2026-12-12 01:01:00.000 [PerfProbe] U;header;default;exit;segmentSec=60.0;frames=100",
        "2026-12-12 01:01:00.000 [PerfProbe] U;default;mod:FS25_<script>;100.00;1.000;3.00;100",
    }, "\n")
    local html = R.render(R.build(log, {}))
    lu.assertNil(html:find("<script>", 1, true))
    lu.assertStrContains(html, "FS25_&lt;script&gt;")
end

function TestFpsReport:testStutterCauseIsTheBiggestPartWhenItTookHalfTheFrame()
    local log = table.concat({
        F("01:00:01.000", 45),
        "2026-12-12 01:00:02.000 [PerfProbe] X;2.0;default;100.00;70.00;30.00;100;0;mod:FS25_A=60.00|game:other=10.00;;veh=3",
        "2026-12-12 01:00:03.000 [PerfProbe] X;3.0;default;100.00;10.00;90.00;100;0;game:other=10.00;;veh=3",
        "2026-12-12 01:00:04.000 [PerfProbe] X;4.0;default;100.00;30.00;70.00;-40000;1;game:other=30.00;;veh=3",
    }, "\n")
    local a = R.build(log, {})
    lu.assertEquals(a.stutters[1].cause, "mod:FS25_A")
    lu.assertEquals(a.stutters[2].cause, "Engine")
    lu.assertEquals(a.stutters[3].cause, "Lua-Speicher aufgeräumt")
end

function TestFpsReport:testNoLowSecondsMeansNoBottleneck()
    local a = R.build(F("01:00:01.000", 60), {})
    lu.assertEquals(a.verdict.kind, "ok")
end

function TestFpsReport:testLowSecondsWithoutGraphicsCardData()
    local a = R.build(F("01:00:01.000", 30), {})
    lu.assertEquals(a.verdict.kind, "nogpu")
end

function TestFpsReport:testStutterCountComesFromTheSeconds()
    local log = table.concat({
        "2026-12-12 01:00:01.000 [PerfProbe] W;1.0;default;30;30.0;33.3;90.0;5;3;0.5;1.0;0.1;0.2;0;3;0;0;1.000;0",
        "2026-12-12 01:00:02.000 [PerfProbe] W;2.0;default;30;30.0;33.3;90.0;5;2;0.5;1.0;0.1;0.2;0;3;0;0;1.000;0",
    }, "\n")
    local a = R.build(log, {})
    lu.assertEquals(a.slowFrames, 5)
    local html = R.render(a)
    lu.assertNil(html:find("Ein Bild im Schnitt", 1, true))   -- no split without the breakdown
end

function TestFpsReport:testNoVerdictFromAFewSecondsOfGraphicsCardData()
    local lines, gpu = {}, {}
    for s = 1, 60 do
        table.insert(lines, F(string.format("01:%02d:%02d.000", math.floor(s / 60), s % 60), 30))
    end
    for s = 1, 5 do
        table.insert(gpu, string.format("2026/12/12 01:00:%02d.500, 5, 1, 7000, 12282, 300, 40.0, 40, P0, 0x0", s))
    end
    local a = R.build(table.concat(lines, "\n"), { table.concat(gpu, "\n") })
    lu.assertEquals(a.verdict.kind, "fewgpu")
    lu.assertStrContains(R.render(a), "Zu wenige Daten der Grafikkarte")
end
