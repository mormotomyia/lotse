# Runs all tests:
#   1. Lua unit tests (LuaJIT, behaves like the Lua 5.1 in FS25)
#   2. Behaviour scenarios in features/*.feature (Gherkin, English)
#   3. PowerShell tool tests (Pester 3.4)
#   powershell -ExecutionPolicy Bypass -File .\tools\test.ps1
#   powershell -ExecutionPolicy Bypass -File .\tools\test.ps1 -LuaOnly -v     (-v and other args go to luaunit)
# Set $env:TEST_ONLY to a Lua pattern to run only matching unit test files.
param([switch]$LuaOnly)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
[Console]::OutputEncoding = [Text.Encoding]::UTF8

$lua = (Get-Command luajit -ErrorAction SilentlyContinue).Source
if (-not $lua) {
    foreach ($c in @("$env:LOCALAPPDATA\Programs\LuaJIT\bin\luajit.exe", "$env:ProgramFiles\LuaJIT\bin\luajit.exe")) {
        if (Test-Path $c) { $lua = $c; break }
    }
}
if (-not $lua) { throw 'luajit not found. Install with: winget install DEVCOM.LuaJIT' }

"== Lua unit tests"
& $lua (Join-Path $root 'tests\run.lua') @args
$luaExit = $LASTEXITCODE
if ($LuaOnly) { exit $luaExit }

"== Behaviour (features/*.feature)"
& $lua (Join-Path $root 'tests\bdd\run_features.lua')
$featureExit = $LASTEXITCODE

"== PowerShell tests"
$result = Invoke-Pester (Join-Path $root 'tests') -PassThru -Quiet
"Pester: $($result.PassedCount) passed, $($result.FailedCount) failed"

if ($luaExit -ne 0 -or $featureExit -ne 0 -or $result.FailedCount -gt 0) { exit 1 }
exit 0
