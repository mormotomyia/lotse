# Summarises the [PerfProbe] lines of an FS25 log.txt per measurement segment (ppTag).
#   powershell -ExecutionPolicy Bypass -File .\tools\analyze.ps1     (Bypass: only if scripts are blocked)
#   .\tools\analyze.ps1                         uses Documents\My Games\FarmingSimulator2025\log.txt
#   .\tools\analyze.ps1 -LogPath C:\x\log.txt -AllRuns -OutFile results\run1.md
param(
    [string]$LogPath,
    [switch]$AllRuns,     # default: only the last map load in the log
    [string]$OutFile,
    [int]$Top = 12
)
$ErrorActionPreference = 'Stop'
$inv = [Globalization.CultureInfo]::InvariantCulture

if (-not $LogPath) {
    $docs = [Environment]::GetFolderPath('MyDocuments')
    $LogPath = Join-Path $docs 'My Games\FarmingSimulator2025\log.txt'
    if (-not (Test-Path $LogPath)) { $LogPath = Join-Path $env:USERPROFILE 'Documents\My Games\FarmingSimulator2025\log.txt' }
}
if (-not (Test-Path $LogPath)) { throw "log.txt not found: $LogPath" }

$marker = '[PerfProbe] '
$rows = New-Object System.Collections.Generic.List[string[]]
foreach ($line in [IO.File]::ReadLines($LogPath)) {
    $i = $line.IndexOf($marker)
    if ($i -lt 0) { continue }
    $f = $line.Substring($i + $marker.Length).Split(';')
    if ($f[0] -eq 'I' -and $f[1] -eq 'start' -and -not $AllRuns) { $rows.Clear() }
    $rows.Add($f)
}
if ($rows.Count -eq 0) { throw "No [PerfProbe] lines in $LogPath - was the mod active?" }

function Num($s) { [double]::Parse($s, $inv) }
function Pct([double[]]$v, [double]$p) {
    if ($v.Count -eq 0) { return [double]::NaN }
    $s = $v | Sort-Object
    $idx = [Math]::Min($s.Count - 1, [Math]::Max(0, [int][Math]::Ceiling($p * $s.Count) - 1))
    return $s[$idx]
}
function F($v, $fmt = '0.00') { if ([double]::IsNaN($v)) { '-' } else { $v.ToString($fmt, $inv) } }

$report = New-Object System.Collections.Generic.List[string]
function Say($s = '') { $report.Add($s) }

Say "# PerfProbe Auswertung: $LogPath"
foreach ($r in $rows) {
    if ($r[0] -eq 'I' -or $r[0] -eq 'H') { Say ('    ' + ($r -join ';')) }
}

$tags = @($rows | Where-Object { $_[0] -in 'W', 'P', 'S', 'T' } | ForEach-Object { if ($_[0] -eq 'T') { $_[1] } else { $_[2] } } | Select-Object -Unique)
$tags = @($tags | Where-Object { $_ -ne 'header' })

foreach ($tag in $tags) {
    Say ''
    Say "## Segment: $tag"

    # --- frame windows (paused windows excluded)
    $w = @($rows | Where-Object { $_[0] -eq 'W' -and $_[2] -eq $tag -and $_[18] -ne '1' })
    if ($w.Count -gt 0) {
        $frames = 0.0; $frameMsSum = 0.0; $slow33 = 0.0; $slow50 = 0.0; $adSum = 0.0; $cpSum = 0.0
        $maxFrame = 0.0; $adMax = 0.0; $cpMax = 0.0
        $fpsPerSec = New-Object System.Collections.Generic.List[double]
        foreach ($x in $w) {
            $n = Num $x[3]
            $frames += $n
            $frameMsSum += $n * (Num $x[5])
            $slow33 += Num $x[7]; $slow50 += Num $x[8]
            $adSum += $n * (Num $x[9]); $cpSum += $n * (Num $x[11])
            $maxFrame = [Math]::Max($maxFrame, (Num $x[6]))
            $adMax = [Math]::Max($adMax, (Num $x[10])); $cpMax = [Math]::Max($cpMax, (Num $x[12]))
            $fpsPerSec.Add((Num $x[4]))
        }
        Say "Dauer: $($w.Count) s, $frames Frames"
        Say "FPS: Mittel $(F (1000 * $frames / $frameMsSum) '0.0'), schlechteste Sekunde $(F (Pct $fpsPerSec.ToArray() 0.0) '0.0'), 5%-Perzentil $(F (Pct $fpsPerSec.ToArray() 0.05) '0.0')"
        Say "Frame-Zeit: Mittel $(F ($frameMsSum / $frames)) ms, Maximum $(F $maxFrame) ms, Frames >33 ms: $(F (100 * $slow33 / $frames) '0.0') %, >50 ms: $(F (100 * $slow50 / $frames) '0.0') %"
        Say "AutoDrive:  $(F ($adSum / $frames)) ms/Frame im Mittel ($(F (100 * $adSum / $frameMsSum) '0.0') % der Frame-Zeit), max $(F $adMax) ms in einem Frame"
        Say "Courseplay: $(F ($cpSum / $frames)) ms/Frame im Mittel ($(F (100 * $cpSum / $frameMsSum) '0.0') % der Frame-Zeit), max $(F $cpMax) ms in einem Frame"
        $q = @($w | ForEach-Object { Num $_[13] } | Where-Object { $_ -ge 0 })
        if ($q.Count -gt 0) {
            $steps = @($w | ForEach-Object { Num $_[14] } | Where-Object { $_ -ge 0 })
            Say "AD-Warteschlange Wegsuche: max $(($q | Measure-Object -Maximum).Maximum), steps/frame Mittel $(F (($steps | Measure-Object -Average).Average) '0.0')"
        }
    }

    # --- pathfinding sessions
    $p = @($rows | Where-Object { $_[0] -eq 'P' -and $_[2] -eq $tag })
    if ($p.Count -gt 0) {
        Say ''
        Say '| Mod | Klasse | Anzahl | Dauer Median s | Dauer p90 s | Dauer max s | CPU Median ms | CPU max ms | groesster Slice ms | Warte-Frames Median | Ergebnisse |'
        Say '|---|---|---|---|---|---|---|---|---|---|---|'
        foreach ($g in ($p | Group-Object { $_[3] + '|' + $_[4] })) {
            $wall = [double[]]@($g.Group | ForEach-Object { (Num $_[6]) / 1000 })
            $cpu = [double[]]@($g.Group | ForEach-Object { Num $_[8] })
            $slice = [double[]]@($g.Group | ForEach-Object { Num $_[9] })
            $queued = [double[]]@($g.Group | ForEach-Object { Num $_[10] })
            $results = ($g.Group | Group-Object { $_[11] } | ForEach-Object { "$($_.Name)=$($_.Count)" }) -join ', '
            $mk = $g.Name.Split('|')
            Say "| $($mk[0]) | $($mk[1]) | $($g.Count) | $(F (Pct $wall 0.5) '0.0') | $(F (Pct $wall 0.9) '0.0') | $(F (Pct $wall 1.0) '0.0') | $(F (Pct $cpu 0.5) '0.0') | $(F (Pct $cpu 1.0) '0.0') | $(F (Pct $slice 1.0) '0.0') | $(F (Pct $queued 0.5) '0') | $results |"
        }
    }

    # --- spikes: which function was the biggest contributor
    $s = @($rows | Where-Object { $_[0] -eq 'S' -and $_[2] -eq $tag })
    if ($s.Count -gt 0) {
        Say ''
        Say "Spike-Frames: $($s.Count) (geloggt, max 10 pro Sekunde). Groesster Verursacher je Spike:"
        $first = $s | ForEach-Object { ($_[6].Split('|')[0]).Split('=')[0] } | Group-Object | Sort-Object Count -Descending | Select-Object -First 8
        foreach ($x in $first) { Say "  $($x.Count) x  $($x.Name)" }
    }

    # --- per-function totals: last T block of this segment
    $t = @($rows | Where-Object { $_[0] -eq 'T' -and $_[1] -eq $tag })
    if ($t.Count -gt 0) {
        # T blocks are cumulative within a segment; keep the last value per label
        $last = @{}
        foreach ($x in $t) { $last[$x[2]] = $x }
        Say ''
        Say "| Funktion (inklusive Unteraufrufe) | Aufrufe | gesamt ms | avg ms/Aufruf | max ms/Aufruf | max ms/Frame | % Wandzeit |"
        Say '|---|---|---|---|---|---|---|'
        $last.Values | Sort-Object { Num $_[4] } -Descending | Select-Object -First $Top | ForEach-Object {
            Say "| $($_[2]) | $($_[3]) | $($_[4]) | $($_[5]) | $($_[6]) | $($_[7]) | $($_[9]) |"
        }
    }
    $z = @($rows | Where-Object { $_[0] -eq 'Z' -and $_[1] -eq $tag } | Select-Object -Last 1)
    if ($z.Count -gt 0) { Say ''; Say "Nie aufgerufen (Hook evtl. wirkungslos): $($z[0][2])" }
}

$report | ForEach-Object { $_ }
if ($OutFile) {
    $dir = Split-Path -Parent $OutFile
    if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Force $dir | Out-Null }
    [IO.File]::WriteAllLines($OutFile, $report, (New-Object Text.UTF8Encoding($false)))
    "Geschrieben: $OutFile"
}
