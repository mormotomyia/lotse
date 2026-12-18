# Starts the AutoDrive network editor (the desktop icon runs this through start-editor.vbs, so no window opens):
# the drive-lab server hidden, stopping by itself a while after the editor's page is closed, then the browser.
# When it runs already, only the browser opens. Decided by the user 2026-12-18 (features/network_editor_start.feature).
#   -Port      the editor's own port (not the lab's 8770)
#   -IdleStop  seconds without a call from the page after which the server stops
#   -NoBrowser only the server, and messages as text instead of a message box (tests)
#   -LuaJit    the LuaJIT to use (default: the one installed; tests give a missing one)
# This file is saved with a BOM: Windows PowerShell reads it as UTF-8 then, for the German messages.
param([int]$Port = 8780, [int]$IdleStop = 180, [switch]$NoBrowser, [string]$LuaJit = '')
$ErrorActionPreference = 'Stop'
$tools = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $tools 'serve-lib.ps1')
$url = "http://localhost:$Port/?editor"

function Show-Message([string]$text, [string]$icon = 'Error') {
    if ($NoBrowser) { Write-Output $text; return }
    Add-Type -AssemblyName System.Windows.Forms
    [System.Windows.Forms.MessageBox]::Show($text, 'AutoDrive-Netz-Editor', 'OK', $icon) | Out-Null
}

function Test-EditorUp {
    try { return [bool](Invoke-RestMethod -Method Post -TimeoutSec 2 "http://localhost:$Port/alive").alive } catch { return $false }
}

if (-not (Test-EditorUp)) {
    $lua = if ($LuaJit) { if (Test-Path $LuaJit -PathType Leaf) { $LuaJit } } else { Find-LuaJit }
    if (-not $lua) {
        Show-Message ("LuaJIT fehlt. Der Editor braucht es zum Rechnen.`n`n" +
                      "So installierst du es: Windows-Taste drücken, 'PowerShell' eingeben, öffnen und dort eingeben:`n`n" +
                      "    winget install DEVCOM.LuaJIT`n`nDanach das Symbol noch einmal doppelklicken.")
        exit 1
    }
    Start-Process powershell -WindowStyle Hidden -ArgumentList @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File',
        ('"' + (Join-Path $tools 'serve.ps1') + '"'), '-Port', $Port, '-IdleStop', $IdleStop)
    $up = $false
    for ($i = 0; $i -lt 60 -and -not $up; $i++) {
        Start-Sleep -Milliseconds 250
        $up = Test-EditorUp
    }
    if (-not $up) {
        Show-Message ("Der Editor ist nicht gestartet (Port $Port antwortet nicht).`n`n" +
                      "Vielleicht belegt ein anderes Programm den Port. Starte den Rechner neu oder frag Claude.")
        exit 1
    }
}
if (-not $NoBrowser) { Start-Process $url }
