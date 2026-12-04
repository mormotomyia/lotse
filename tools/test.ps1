# Runs all tests: Lua (LuaJIT, behaves like the Lua 5.1 in FS25) and the PowerShell tools (Pester 3.4).
#   powershell -ExecutionPolicy Bypass -File .\tools\test.ps1
#   powershell -ExecutionPolicy Bypass -File .\tools\test.ps1 -LuaOnly -v     (-v and other args go to luaunit)
param([switch]$LuaOnly)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot

$lua = (Get-Command luajit -ErrorAction SilentlyContinue).Source
if (-not $lua) {
    foreach ($c in @("$env:LOCALAPPDATA\Programs\LuaJIT\bin\luajit.exe", "$env:ProgramFiles\LuaJIT\bin\luajit.exe")) {
        if (Test-Path $c) { $lua = $c; break }
    }
}
if (-not $lua) { throw 'luajit not found. Install with: winget install DEVCOM.LuaJIT' }

"== Lua tests"
& $lua (Join-Path $root 'tests\run.lua') @args
$luaExit = $LASTEXITCODE

$pesterFailed = 0
if (-not $LuaOnly) {
    "== PowerShell tests"
    $result = Invoke-Pester (Join-Path $root 'tests') -PassThru -Quiet
    $pesterFailed = $result.FailedCount
    "Pester: $($result.PassedCount) passed, $($result.FailedCount) failed"
}

if ($luaExit -ne 0 -or $pesterFailed -gt 0) { exit 1 }
exit 0
