# Pester 3.4 tests of starting the network editor alone: the install step and the desktop icon's launcher
# (decided by the user 2026-12-18, features/network_editor_start.feature)
$here = Split-Path -Parent $MyInvocation.MyCommand.Path

function Get-ServerProcesses([int]$port) {
    @(Get-CimInstance Win32_Process -Filter "Name = 'powershell.exe'" |
      Where-Object { $_.CommandLine -like '*serve.ps1*' -and $_.CommandLine -like "*-Port $port *" })
}

Describe 'Install-NetworkEditor.ps1' {
    $target = Join-Path $TestDrive 'AutoDrive-Netz-Editor'
    $desk = Join-Path $TestDrive 'Desktop'
    New-Item -ItemType Directory $desk | Out-Null
    & (Join-Path $here 'Install-NetworkEditor.ps1') -Target $target -Desktop $desk | Out-Null
    It 'copies what the editor needs into one folder of its own' {
        foreach ($f in @('tools\serve.ps1', 'tools\serve-lib.ps1', 'tools\Start-NetworkEditor.ps1', 'tools\start-editor.vbs',
                         'web\index.html', 'lua\network\ADEdit.lua', 'lua\network\ADCheck.lua', 'edit.lua', 'network.lua',
                         'check.lua', 'editor.ico')) {
            Test-Path (Join-Path $target $f) | Should Be $true
        }
    }
    It 'copies nothing of the lab that the editor does not need' {
        Test-Path (Join-Path $target 'tests') | Should Be $false
        Test-Path (Join-Path $target 'notes') | Should Be $false
        Test-Path (Join-Path $target 'tools\serve-lib.Tests.ps1') | Should Be $false
    }
    It 'puts the icon on the desktop, starting the launcher without a window, with its own picture' {
        $lnk = Join-Path $desk 'AutoDrive-Netz-Editor.lnk'
        Test-Path $lnk | Should Be $true
        $s = (New-Object -ComObject WScript.Shell).CreateShortcut($lnk)
        $s.TargetPath | Should Match 'wscript\.exe$'
        $s.Arguments | Should Match ([regex]::Escape((Join-Path $target 'tools\start-editor.vbs')))
        $s.IconLocation | Should Match 'editor\.ico'
    }
    It 'installing again brings it up to date' {
        Set-Content (Join-Path $target 'web\index.html') 'old'
        & (Join-Path $here 'Install-NetworkEditor.ps1') -Target $target -Desktop $desk | Out-Null
        (Get-Content (Join-Path $target 'web\index.html') -Raw) | Should Match 'Netz bearbeiten'
    }
}

Describe 'Start-NetworkEditor.ps1' {
    $port = 8840 + (Get-Random -Maximum 50)
    $launcher = Join-Path $here 'Start-NetworkEditor.ps1'
    It 'starts the hidden server, and a second start starts no second one' {
        & $launcher -Port $port -NoBrowser -IdleStop 20 | Out-Null
        (Invoke-RestMethod -Method Post "http://localhost:$port/alive").alive | Should Be $true
        & $launcher -Port $port -NoBrowser -IdleStop 20 | Out-Null
        @(Get-ServerProcesses $port).Count | Should Be 1
    }
    Get-ServerProcesses $port | ForEach-Object { Stop-Process -Id $_.ProcessId -ErrorAction SilentlyContinue }
}

Describe 'Start-NetworkEditor.ps1 without LuaJIT' {
    $port = 8890 + (Get-Random -Maximum 50)
    $out = & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $here 'Start-NetworkEditor.ps1') -Port $port -NoBrowser `
             -LuaJit (Join-Path $TestDrive 'nope\luajit.exe')
    $code = $LASTEXITCODE
    It 'says in German what is missing and how to install it' {
        ($out -join "`n") | Should Match 'LuaJIT fehlt'
        ($out -join "`n") | Should Match 'winget install DEVCOM\.LuaJIT'
        $code | Should Be 1
    }
    It 'starts no server' { @(Get-ServerProcesses $port).Count | Should Be 0 }
}
