# Pester 3.4 tests for the PowerShell tools (runs on stock Windows PowerShell 5.1).
#   powershell -ExecutionPolicy Bypass -Command "Invoke-Pester .\tests\tools.Tests.ps1"
$root = Split-Path -Parent $PSScriptRoot
$tools = Join-Path $root 'tools'
$fixture = Join-Path $PSScriptRoot 'fixtures\perfprobe_log.txt'

function Invoke-Tool([string]$script, [string[]]$arguments) {
    # the tools write expected errors to stderr; a caller's 'Stop' preference must not turn them into test failures
    $ErrorActionPreference = 'Continue'
    $out =& powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $tools $script) @arguments 2>&1 | Out-String
    return @{ Output = $out; ExitCode = $LASTEXITCODE }
}

Describe 'analyze.ps1' {
    $r = Invoke-Tool 'analyze.ps1' @('-LogPath', $fixture)

    It 'succeeds' {
        $r.ExitCode | Should Be 0
    }
    It 'uses only the last game run by default' {
        $r.Output | Should Not Match 'oldrun'
        $r.Output | Should Match 'map=MapUS'
    }
    It 'reports one section per segment' {
        $r.Output | Should Match '## Segment: default'
        $r.Output | Should Match '## Segment: cp3'
    }
    It 'weights mod time by frames and skips paused windows' {
        # cp3: (40*6.5 + 35*8.0) / 75 = 7.20 ms; the paused window (10 frames, 0 ms) is ignored
        $r.Output | Should Match 'Courseplay: 7\.20 ms/Frame'
        $r.Output | Should Match 'Dauer: 2 s, 75 Frames'
    }
    It 'summarises pathfinding sessions per mod and class' {
        $r.Output | Should Match '\| CP \| HybridAStarWithAStarInTheMiddle \| 1 \| 5\.4 \|'
        $r.Output | Should Match '\| AD \| PathFinderModule \| 1 \| 21\.0 \|.*\| 900 \|'
    }
    It 'names the biggest cause of spikes' {
        $r.Output | Should Match '1 x  CP PathfinderController\.update'
    }
    It 'lists hooks that were never called' {
        $r.Output | Should Match 'Nie aufgerufen.*CP CpAIWorker\.onDraw'
    }
    It 'includes earlier runs with -AllRuns' {
        (Invoke-Tool 'analyze.ps1' @('-LogPath', $fixture, '-AllRuns')).Output | Should Match '## Segment: oldrun'
    }
    It 'writes the report to -OutFile' {
        $outFile = Join-Path $TestDrive 'sub\report.md'
        Invoke-Tool 'analyze.ps1' @('-LogPath', $fixture, '-OutFile', $outFile) | Out-Null
        $outFile | Should Exist
        (Get-Content $outFile -Raw) | Should Match '## Segment: cp3'
    }
    It 'fails when the log has no probe lines' {
        $empty = Join-Path $TestDrive 'empty.txt'
        Set-Content $empty 'nothing here'
        (Invoke-Tool 'analyze.ps1' @('-LogPath', $empty)).ExitCode | Should Not Be 0
    }
}

Describe 'build.ps1' {
    $outDir = Join-Path $TestDrive 'dist'
    $modsDir = Join-Path $TestDrive 'mods'
    New-Item -ItemType Directory -Force $modsDir | Out-Null
    $r = Invoke-Tool 'build.ps1' @('-OutDir', $outDir, '-Install', '-ModsDir', $modsDir)

    It 'succeeds' {
        $r.ExitCode | Should Be 0
    }
    It 'writes the zip into -OutDir' {
        Join-Path $outDir 'FS25_PerfProbe.zip' | Should Exist
    }
    It 'puts modDesc.xml, script and icon at the zip root' {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $zip = [IO.Compression.ZipFile]::OpenRead((Join-Path $outDir 'FS25_PerfProbe.zip'))
        try { $names = @($zip.Entries | ForEach-Object { $_.FullName }) } finally { $zip.Dispose() }
        ($names -contains 'modDesc.xml') | Should Be $true
        ($names -contains 'PerfProbe.lua') | Should Be $true
        ($names -contains 'icon_PerfProbe.dds') | Should Be $true
        @($names | Where-Object { $_ -match '\\' }).Count | Should Be 0
    }
    It 'installs into -ModsDir instead of the real mods folder' {
        Join-Path $modsDir 'FS25_PerfProbe.zip' | Should Exist
    }
    It 'rejects unknown parameters instead of silently ignoring them' {
        (Invoke-Tool 'build.ps1' @('-OutDir', $outDir, '-Bogus', 'x')).ExitCode | Should Not Be 0
    }
    It 'fails when -ModsDir does not exist' {
        (Invoke-Tool 'build.ps1' @('-OutDir', $outDir, '-Install', '-ModsDir', (Join-Path $TestDrive 'nope'))).ExitCode | Should Not Be 0
    }
}

Describe 'make-icon.ps1' {
    It 'writes a 256x256 uncompressed DDS' {
        $icon = Join-Path $TestDrive 'icon.dds'
        (Invoke-Tool 'make-icon.ps1' @('-Path', $icon)).ExitCode | Should Be 0
        $bytes = [IO.File]::ReadAllBytes($icon)
        [Text.Encoding]::ASCII.GetString($bytes, 0, 4) | Should Be 'DDS '
        [BitConverter]::ToUInt32($bytes, 12) | Should Be 256
        [BitConverter]::ToUInt32($bytes, 16) | Should Be 256
        $bytes.Length | Should Be (128 + 256 * 256 * 4)
    }
}

Describe 'gpu-log.ps1' {
    $out = Join-Path $env:TEMP ("gpu-log-test-" + [guid]::NewGuid())

    It 'logs nothing and ends when the game does not run' {
        $r = Invoke-Tool 'gpu-log.ps1' @('-OutDir', $out, '-ProcessName', 'NoSuchGame12345', '-WaitMinutes', '0')
        $r.ExitCode | Should Be 0
        $r.Output | Should Match 'Game not running'
        Test-Path $out | Should Be $false
    }
    It 'fails clearly when nvidia-smi is missing' {
        $self = (Get-Process -Id $PID).ProcessName
        $r = Invoke-Tool 'gpu-log.ps1' @('-OutDir', $out, '-ProcessName', $self, '-WaitMinutes', '0', '-NvidiaSmi', 'no-such-smi-tool')
        $r.ExitCode | Should Not Be 0
        $r.Output | Should Match 'nvidia-smi not found'
    }
}
