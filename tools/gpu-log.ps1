# Writes the graphics card's load and memory to a CSV file while Farming Simulator 25 runs (nvidia-smi, comes
# with the NVIDIA driver). tools/fps_report.lua puts it next to PerfProbe's frame times.
#   powershell -ExecutionPolicy Bypass -File .\tools\gpu-log.ps1                 wait for the game, log until it ends
#   powershell -ExecutionPolicy Bypass -File .\tools\gpu-log.ps1 -WaitMinutes 0  only if the game already runs
# Only reads values; changes nothing on the system or the graphics card.
[CmdletBinding()]
param(
    [string]$OutDir,
    [string]$ProcessName = 'FarmingSimulator2025Game',
    [int]$WaitMinutes = 720,
    [int]$IntervalMs = 500,
    [string]$NvidiaSmi = 'nvidia-smi'
)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
if (-not $OutDir) { $OutDir = Join-Path $root 'results' }

function Get-Game { Get-Process -Name $ProcessName -ErrorAction SilentlyContinue | Select-Object -First 1 }

$deadline = (Get-Date).AddMinutes($WaitMinutes)
$game = Get-Game
while (-not $game -and (Get-Date) -lt $deadline) {
    Start-Sleep -Seconds 5
    $game = Get-Game
}
if (-not $game) {
    "Game not running ($ProcessName); nothing logged."
    exit 0
}

$smi = (Get-Command $NvidiaSmi -ErrorAction SilentlyContinue).Source
if (-not $smi) { throw "nvidia-smi not found ($NvidiaSmi)" }

New-Item -ItemType Directory -Force $OutDir | Out-Null
$file = Join-Path $OutDir ("gpu-{0}.csv" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
$query = 'timestamp,utilization.gpu,utilization.memory,memory.used,memory.total,clocks.gr,power.draw,temperature.gpu,pstate,clocks_throttle_reasons.active'
$smiArgs = @("--query-gpu=$query", '--format=csv,nounits', "-lms", "$IntervalMs", '-f', $file)
$p = Start-Process -FilePath $smi -ArgumentList $smiArgs -WindowStyle Hidden -PassThru
"Logging the graphics card to $file (game pid $($game.Id), every $IntervalMs ms)"
try {
    $game.WaitForExit()
} finally {
    if (-not $p.HasExited) { Stop-Process -Id $p.Id -Force }
}
"Game ended; $((Get-Content $file | Measure-Object -Line).Lines) lines in $file"
