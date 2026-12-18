# Runs every test on all cores at once: the Lua unit tests (tests/ and drive-lab/tests/), the behaviour scenarios
# (features/*.feature) and the Pester tests. Each test file is a process of its own; a file that takes long is split
# into pieces by its test methods, so the slowest single test, not the sum, decides how long the run takes.
#   powershell -ExecutionPolicy Bypass -File .\tools\test-all.ps1
#   powershell -ExecutionPolicy Bypass -File .\tools\test-all.ps1 -Only 'headland|field_work'   (pieces whose name matches)
#   powershell -ExecutionPolicy Bypass -File .\tools\test-all.ps1 -Skip 'demo_run|field_logistics'      (leave pieces out)
#   powershell -ExecutionPolicy Bypass -File .\tools\test-all.ps1 -Jobs 8                      (fewer cores, e.g. while playing)
#   pwsh tools/test-all.ps1 -Shard 2 -Shards 6 -Skip '^pester/'     (the CI: this machine runs the 3rd of 6 parts)
# How long each test took is kept in build/test-times.txt of the main checkout (all worktrees share it) and decides
# how files are split, which piece starts first and which part of the CI runs it. Where there is none (a fresh
# clone, the CI) tests/test-times.txt is used: the times of a full run, written with -SaveTimes and committed.
# The logs of the last run are in build/test-run/ of this checkout.
param(
    [int]$Jobs = [Environment]::ProcessorCount,
    [string]$Only = '',
    [string]$Skip = '',
    [int]$Timeout = 900,   # seconds a piece may take; then it is stopped and counts as failed
    [int]$Shard = 0,       # with -Shards: which part this machine runs, 0 .. Shards-1
    [int]$Shards = 1,      # into how many parts of about the same time the pieces are split (one per CI machine)
    [switch]$SaveTimes,    # after the run, write the times to tests/test-times.txt too (for the CI; then commit it)
    [switch]$NoSplit
)
if ($Shards -lt 1 -or $Shard -lt 0 -or $Shard -ge $Shards) { throw "-Shard must be 0 .. $($Shards - 1)" }
$ErrorActionPreference = 'Stop'
$root = (Split-Path -Parent $PSScriptRoot) -replace '\\', '/'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$onWindows = ($PSVersionTable.PSEdition -ne 'Core') -or $IsWindows

# --- tools -------------------------------------------------------------------------------------------------------
$lua = (Get-Command luajit -ErrorAction SilentlyContinue).Source
if (-not $lua) {
    foreach ($c in @("$env:LOCALAPPDATA\Programs\LuaJIT\bin\luajit.exe", "$env:ProgramFiles\LuaJIT\bin\luajit.exe")) {
        if ($c -and (Test-Path $c)) { $lua = $c; break }
    }
}
if (-not $lua) { throw 'luajit not found. Install with: winget install DEVCOM.LuaJIT' }
$shellExe = if ($onWindows) { 'powershell' } else { 'pwsh' }

# --- the game's own Lua, for the checks against the game's code (as tools/test.ps1; skipped where there is no game)
$gameSourceZip = Join-Path ${env:ProgramFiles(x86)} 'Steam\steamapps\common\Farming Simulator 25\sdk\debugger\gameSource.zip'
$gameSource = "$root/build/gamesource"
if (${env:ProgramFiles(x86)} -and (Test-Path $gameSourceZip)) {
    $stamp = "$gameSource/stamp.txt"
    $zipStamp = (Get-Item $gameSourceZip).LastWriteTimeUtc.Ticks.ToString()
    if (-not (Test-Path $stamp) -or (Get-Content $stamp -Raw).Trim() -ne $zipStamp) {
        if (Test-Path $gameSource) { Remove-Item $gameSource -Recurse -Force }
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [IO.Compression.ZipFile]::ExtractToDirectory($gameSourceZip, $gameSource)
        Set-Content -Path $stamp -Value $zipStamp
    }
} else {
    "(no game installed: the checks against the game's code skip themselves)"
}

# --- times of earlier runs -----------------------------------------------------------------------------------------
# one line per test: <file key> TAB <test name> TAB <seconds>; the test name * is the whole process of that file
$commonDir = (& git -C $root rev-parse --path-format=absolute --git-common-dir 2>$null)
$mainRoot = if ($LASTEXITCODE -eq 0 -and $commonDir) { Split-Path -Parent $commonDir } else { $root }
$timesFile = Join-Path $mainRoot 'build/test-times.txt'
$committedTimes = "$root/tests/test-times.txt"
$times = @{}
$readFrom = if (Test-Path $timesFile) { $timesFile } elseif (Test-Path $committedTimes) { $committedTimes } else { $null }
if ($readFrom) {
    foreach ($line in Get-Content $readFrom) {
        $p = $line -split "`t"
        if ($p.Count -eq 3) {
            if (-not $times.ContainsKey($p[0])) { $times[$p[0]] = @{} }
            $times[$p[0]][$p[1]] = [double]$p[2]
        }
    }
}

# --- the pieces ----------------------------------------------------------------------------------------------------
$runDir = "$root/build/test-run"
if (Test-Path $runDir) { Remove-Item $runDir -Recurse -Force }
New-Item -ItemType Directory -Force $runDir | Out-Null

function Get-LuaPattern([string]$name) {
    # the test's full name as an anchored Lua pattern
    '^' + [regex]::Replace($name, '[\^\$\(\)%\.\[\]\*\+\-\?]', '%$0') + '$'
}

$units = New-Object System.Collections.ArrayList
function Add-Unit($name, $key, $kind, $command, $envVars, $est) {
    $safe = $name -replace '[^\w.-]', '_'
    [void]$units.Add([pscustomobject]@{
        Name = $name; Key = $key; Kind = $kind; Command = $command; Env = $envVars; Est = $est
        Log = "$runDir/$safe.log"; Xml = "$runDir/$safe.xml"; Proc = $null; Exit = $null; Secs = 0.0
    })
}

$luaFiles = @()
foreach ($suite in @(@{ Dir = 'tests'; Runner = 'tests/run.lua' }, @{ Dir = 'drive-lab/tests'; Runner = 'drive-lab/tests/run.lua' })) {
    foreach ($f in Get-ChildItem "$root/$($suite.Dir)" -Filter 'test_*.lua' | Sort-Object Name) {
        $luaFiles += @{ Key = "$($suite.Dir)/$($f.BaseName)"; File = $f.BaseName; Runner = $suite.Runner }
    }
}

# how long a piece may take: the whole run spread over the cores, but never less than the slowest single test
$total = 0.0; $longest = 0.0
foreach ($lf in $luaFiles) {
    $t = $times[$lf.Key]
    if ($t) {
        $total += $(if ($t.ContainsKey('*')) { $t['*'] } else { ($t.Values | Measure-Object -Sum).Sum })
        foreach ($k in $t.Keys) { if ($k -ne '*' -and $t[$k] -gt $longest) { $longest = $t[$k] } }
    }
}
$target = [Math]::Max($longest, $total / [Math]::Max(1, $Jobs * $Shards * 1.5))

$unitRunner = "$root/tools/run-unit.lua"
foreach ($lf in $luaFiles) {
    $baseEnv = @{ UNIT_RUNNER = $lf.Runner; TEST_ONLY = '^' + $lf.File + '$'; PESTER = '0'
                  GAME_SOURCE = $gameSource; LOTSE_GAMESOURCE = $gameSource }
    $t = $times[$lf.Key]
    $tests = @()
    if ($t) { $tests = @($t.Keys | Where-Object { $_ -ne '*' } | Sort-Object { -$t[$_] }) }
    $sum = 0.0; foreach ($n in $tests) { $sum += $t[$n] }
    $whole = if ($t -and $t.ContainsKey('*')) { $t['*'] } elseif ($t) { $sum } else { 1e6 }  # unknown: start first
    $overhead = [Math]::Max(0, $whole - $sum)
    $pieces = 1
    if (-not $NoSplit -and $tests.Count -gt 1 -and $whole -gt $target) {
        $pieces = [Math]::Min($tests.Count, [int][Math]::Ceiling($whole / $target))
    }
    if ($pieces -le 1) {
        $e = $baseEnv.Clone(); $e.UNIT_ARGS = "-o`njunit`n-n`n$runDir/$($lf.File).xml"
        Add-Unit $lf.File $lf.Key 'luaunit' "`"$lua`" `"$unitRunner`"" $e $whole
        continue
    }
    # the longest first, each into the piece with the least so far; the last piece runs everything the others do
    # not, so a test added since the times were taken is run too
    $bins = @(); for ($i = 0; $i -lt $pieces; $i++) { $bins += , (New-Object System.Collections.ArrayList) }
    $load = New-Object double[] $pieces
    foreach ($n in $tests) {
        $min = 0; for ($i = 1; $i -lt $pieces; $i++) { if ($load[$i] -lt $load[$min]) { $min = $i } }
        [void]$bins[$min].Add($n); $load[$min] += $t[$n]
    }
    $others = @()
    for ($i = 0; $i -lt $pieces; $i++) {
        $name = "$($lf.File)#$($i + 1)of$pieces"
        $luArgs = @('-o', 'junit', '-n', "$runDir/$($name -replace '[^\w.-]', '_').xml")
        if ($i -lt $pieces - 1) {
            foreach ($n in $bins[$i]) { $luArgs += @('-p', (Get-LuaPattern $n)); $others += $n }
        } else {
            foreach ($n in $others) { $luArgs += @('-x', (Get-LuaPattern $n)) }
        }
        $e = $baseEnv.Clone(); $e.UNIT_ARGS = ($luArgs -join "`n")
        Add-Unit $name $lf.Key 'luaunit' "`"$lua`" `"$unitRunner`"" $e ($load[$i] + $overhead)
    }
}

# the behaviour scenarios of the mod (features/*.feature), one process per file; drive-lab's own are checked by its
# test_features
foreach ($f in @(if (Test-Path "$root/features") { Get-ChildItem "$root/features" -Filter '*.feature' | Sort-Object Name })) {
    $key = 'features/' + $f.Name
    $t = $times[$key]
    Add-Unit $f.BaseName $key 'plain' "`"$lua`" `"$root/tests/bdd/run_features.lua`"" `
        @{ GAME_SOURCE = $gameSource; FEATURE_ONLY = $f.Name } $(if ($t) { $t['*'] } else { 1e6 })
}

# Pester, one process per file
foreach ($f in @(Get-ChildItem "$root/tests" -Filter '*.Tests.ps1' -Recurse) + @(Get-ChildItem "$root/drive-lab/tools" -Filter '*.Tests.ps1')) {
    $key = 'pester/' + $f.Name
    $t = $times[$key]
    $path = $f.FullName -replace "'", "''"
    # (the tests are written for Pester 3.4, which Windows ships; Pester 5 no longer reads "Should Be")
    $cmd = "$shellExe -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command `"Import-Module Pester -MaximumVersion 4.99; Invoke-Pester -Script '$path' -EnableExit`""
    Add-Unit $f.BaseName $key 'pester' $cmd @{} $(if ($t) { $t['*'] } else { 1e6 })
}

$piecesOf = @{}
foreach ($u in $units) { $piecesOf[$u.Key] = 1 + $(if ($piecesOf.ContainsKey($u.Key)) { $piecesOf[$u.Key] } else { 0 }) }
if ($Only) { $units =[System.Collections.ArrayList]@($units | Where-Object { $_.Name -match $Only -or $_.Key -match $Only }) }
if ($Skip) { $units = [System.Collections.ArrayList]@($units | Where-Object { -not ($_.Name -match $Skip -or $_.Key -match $Skip) }) }
if ($Shards -gt 1) {
    # the longest first, each to the part with the least so far: every machine gets about the same time
    $load = New-Object double[] $Shards
    $mine = New-Object System.Collections.ArrayList
    foreach ($u in ($units | Sort-Object @{ Expression = { -$_.Est } }, Name)) {
        $min = 0; for ($i = 1; $i -lt $Shards; $i++) { if ($load[$i] -lt $load[$min]) { $min = $i } }
        $load[$min] += [Math]::Min($u.Est, 600)   # (unknown pieces count 1e6: spread them as if long)
        if ($min -eq $Shard) { [void]$mine.Add($u) }
    }
    "== part $($Shard + 1) of $($Shards): $($mine.Count) of $($units.Count) pieces"
    $units = $mine
}
if ($units.Count -eq 0) { "no tests left (-Only '$Only', -Skip '$Skip')"; exit 0 }

# --- run -----------------------------------------------------------------------------------------------------------
function Start-Unit($u) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $redirect = "$($u.Command) > `"$($u.Log)`" 2>&1"
    if ($onWindows) {
        $psi.FileName = $env:ComSpec
        $psi.Arguments = "/d /s /c `"$redirect`""
    } else {
        $psi.FileName = '/bin/sh'
        $psi.ArgumentList.Add('-c'); $psi.ArgumentList.Add($redirect)
    }
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.WorkingDirectory = $root
    foreach ($k in $u.Env.Keys) { $psi.EnvironmentVariables[$k] = [string]$u.Env[$k] }
    $u.Proc = [Diagnostics.Process]::Start($psi)
    $u | Add-Member -NotePropertyName Clock -NotePropertyValue ([Diagnostics.Stopwatch]::StartNew()) -Force
}

function Invoke-Pool($list, [int]$cores) {
    # the longest first; a new one starts as soon as one ends
    $queue = [System.Collections.ArrayList]@($list | Sort-Object { -$_.Est })
    $running = New-Object System.Collections.ArrayList
    $done = 0
    while ($queue.Count -gt 0 -or $running.Count -gt 0) {
        while ($running.Count -lt $cores -and $queue.Count -gt 0) {
            $u = $queue[0]; $queue.RemoveAt(0)
            Start-Unit $u
            [void]$running.Add($u)
        }
        Start-Sleep -Milliseconds 50
        foreach ($u in @($running)) {
            if (-not $u.Proc.HasExited -and $u.Clock.Elapsed.TotalSeconds -gt $Timeout) {
                # the shell and the test process under it
                if ($onWindows) { & taskkill /T /F /PID $u.Proc.Id 2>&1 | Out-Null }
                else { & pkill -KILL -P $u.Proc.Id 2>&1 | Out-Null; $u.Proc.Kill() }
                $u.Proc.WaitForExit()
                Add-Content -Path $u.Log -Value "`n(stopped by tools/test-all.ps1 after $Timeout s: -Timeout)" -Encoding UTF8
                $u | Add-Member -NotePropertyName TimedOut -NotePropertyValue $true -Force
            }
            if ($u.Proc.HasExited) {
                $u.Proc.WaitForExit()
                $u.Exit = if ($u.TimedOut) { -1 } else { $u.Proc.ExitCode }
                $u.Secs = $u.Clock.Elapsed.TotalSeconds
                $running.Remove($u)
                $done++
                $mark = if ($u.Exit -eq 0) { 'ok  ' } elseif ($u.TimedOut) { 'TIME' } else { 'FAIL' }
                '{0} [{1,3}/{2}] {3,6:N1} s  {4}' -f $mark, $done, @($list).Count, $u.Secs, $u.Name
            }
        }
    }
}

$wall = [Diagnostics.Stopwatch]::StartNew()
"== $($units.Count) pieces on $Jobs cores"
Invoke-Pool $units $Jobs

# A piece that failed runs once more, with only the other failed ones beside it: some older tests assert wall-clock
# times and fail on a busy machine. Green then is reported, not hidden; red again is red.
$firstFailed = @($units | Where-Object { $_.Exit -ne 0 -and -not $_.TimedOut })
if ($firstFailed.Count -gt 0) {
    ''
    "== once more, the $($firstFailed.Count) failed pieces without the others"
    foreach ($u in $firstFailed) {
        if (Test-Path $u.Log) { Move-Item -Force $u.Log ($u.Log -replace '\.log$', '.busy.log') }
        $u | Add-Member -NotePropertyName BusySecs -NotePropertyValue $u.Secs -Force
    }
    Invoke-Pool $firstFailed $Jobs
}
$wall.Stop()
$onlyAlone = @($firstFailed | Where-Object { $_.Exit -eq 0 })

# --- results -------------------------------------------------------------------------------------------------------
$failed = @($units | Where-Object { $_.Exit -ne 0 })
$testCount = 0; $skipCount = 0
$measured = @{}   # key -> test -> seconds (this run)
$wholes = @{}     # key -> seconds of all its pieces together
foreach ($u in $units) {
    if (-not $wholes.ContainsKey($u.Key)) { $wholes[$u.Key] = 0.0 }
    $wholes[$u.Key] += $u.Secs
    if ($u.Kind -eq 'luaunit' -and (Test-Path $u.Xml)) {
        [xml]$x = Get-Content $u.Xml -Raw -Encoding UTF8
        foreach ($tc in $x.testsuites.testsuite.testcase) {
            $testCount++
            if (-not $measured.ContainsKey($u.Key)) { $measured[$u.Key] = @{} }
            $measured[$u.Key][$tc.name] = [double]$tc.time
        }
    }
    if (Test-Path $u.Log) {
        $m = Select-String -Path $u.Log -Pattern '^Skipped (\d+) ' | Select-Object -First 1
        if ($m) { $skipCount += [int]$m.Matches[0].Groups[1].Value }
    }
}

foreach ($u in $failed) {
    ''
    "==== FAILED: $($u.Name) (exit $($u.Exit)), log $($u.Log)"
    if (Test-Path $u.Log) {
        Get-Content $u.Log -Encoding UTF8 | Where-Object { $_ -notmatch '^# Start(ed|ing) ' } | Select-Object -Last 60
    }
}

# keep the times. A file run whole: its times replace the earlier ones (a test renamed or removed goes). Only some of
# its pieces run (-Only): the tests run update theirs, the rest and the whole file's time stay. Files not run stay.
$inv = [Globalization.CultureInfo]::InvariantCulture
foreach ($key in $wholes.Keys) {
    $ranAll = @($units | Where-Object { $_.Key -eq $key }).Count -eq $piecesOf[$key]
    if ($ranAll -or -not $times.ContainsKey($key)) { $times[$key] = @{ '*' = $wholes[$key] } }
    if ($measured.ContainsKey($key)) { foreach ($n in $measured[$key].Keys) { $times[$key][$n] = $measured[$key][$n] } }
}
# (only files that are still there: a removed test file's times go)
$lines = foreach ($key in ($times.Keys | Where-Object { $piecesOf.ContainsKey($_) } | Sort-Object)) {
    foreach ($n in ($times[$key].Keys | Sort-Object)) { "$key`t$n`t" + $times[$key][$n].ToString('0.###', $inv) }
}
New-Item -ItemType Directory -Force (Split-Path -Parent $timesFile) | Out-Null
$tmp = "$timesFile.$PID.tmp"
Set-Content -Path $tmp -Value $lines -Encoding UTF8
Move-Item -Force $tmp $timesFile
if ($SaveTimes) {
    # LF line ends and no BOM, the same on every machine
    [IO.File]::WriteAllText($committedTimes, (($lines -join "`n") + "`n"), (New-Object Text.UTF8Encoding $false))
    "Times written to tests/test-times.txt (commit it: the CI splits its parts by it)"
}

$cpu = ($units | Measure-Object -Property Secs -Sum).Sum
''
'Slowest pieces:'
$units | Sort-Object { -$_.Secs } | Select-Object -First 5 | ForEach-Object { '  {0,6:N1} s  {1}' -f $_.Secs, $_.Name }
''
$summary = '{0} Lua tests and {1} other pieces in {2:N0} s on {3} cores (one after the other: {4:N0} s){5}' -f `
    $testCount, @($units | Where-Object { $_.Kind -ne 'luaunit' }).Count, $wall.Elapsed.TotalSeconds, $Jobs, $cpu, `
    $(if ($skipCount -gt 0) { ", $skipCount skipped" } else { '' })
if ($onlyAlone.Count -gt 0) {
    "Green only without the others (they measure wall-clock time; the busy run's log is *.busy.log): " + `
        (($onlyAlone | ForEach-Object { $_.Name }) -join ', ')
}
if ($failed.Count -eq 0) {
    "All green: $summary"
    exit 0
}
"FAILED: $($failed.Count) of $($units.Count) pieces ($(($failed | ForEach-Object { $_.Name }) -join ', ')). $summary"
exit 1
