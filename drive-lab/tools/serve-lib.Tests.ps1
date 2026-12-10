# Pester 3.4 tests of the drive-lab web server's helpers
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $here 'serve-lib.ps1')

Describe 'Test-ChallengeName' {
    It 'takes plain names' { Test-ChallengeName 'reverse-bend_15' | Should Be $true }
    It 'refuses paths and odd characters' {
        Test-ChallengeName '..\secret' | Should Be $false
        Test-ChallengeName 'a/b' | Should Be $false
        Test-ChallengeName '' | Should Be $false
    }
}

Describe 'Resolve-WebFile' {
    $web = Join-Path $TestDrive 'web'
    New-Item -ItemType Directory $web | Out-Null
    Set-Content (Join-Path $web 'index.html') 'x'
    It 'serves index.html for /' { Resolve-WebFile $web '/' | Should Be (Join-Path $web 'index.html') }
    It 'never leaves web/' { Resolve-WebFile $web '/../serve.ps1' | Should Be $null }
    It 'knows nothing it does not have' { Resolve-WebFile $web '/nope.js' | Should Be $null }
}

Describe 'Invoke-LabRun' {
    $lua = Find-LuaJit
    $lab = Split-Path -Parent $here
    It 'runs a challenge with LuaJIT' {
        $out = Invoke-LabRun $lua $lab '{"vehicle":"rig","sections":[{"points":[{"x":0,"z":0},{"x":0,"z":10}]}]}'
        $out | Should Match '"finished":true'
    }
}

Describe 'Invoke-LabRun with plan.lua' {
    $lua = Find-LuaJit
    $lab = Split-Path -Parent $here
    It 'plans a way' {
        $out = Invoke-LabRun $lua $lab '{"vehicle":"rig","start":{"x":0,"z":0,"yaw":0},"goal":{"x":0,"z":30,"yaw":0}}' 'plan.lua'
        $out | Should Match '"sections"'
    }
}

Describe 'Get-MapName' {
    It 'reads <MapName> from the head of an AutoDrive config' {
        $f = Join-Path $TestDrive 'ad.xml'
        Set-Content $f "<?xml version=`"1.0`"?>`n<AutoDrive>`n    <version>3.0.1.4</version>`n    <MapName>Flat_Acres_4X_map</MapName>`n</AutoDrive>"
        Get-MapName $f | Should Be 'Flat_Acres_4X_map'
    }
    It 'is empty without one' {
        $f = Join-Path $TestDrive 'none.xml'
        Set-Content $f '<AutoDrive></AutoDrive>'
        Get-MapName $f | Should Be ''
    }
}

Describe 'Get-NetworkList' {
    $games = Join-Path $TestDrive 'My Games'
    $labNets = Join-Path $TestDrive 'networks'
    foreach ($n in 1, 2, 10) { New-Item -ItemType Directory (Join-Path $games "savegame$n") | Out-Null }
    Set-Content (Join-Path $games 'savegame1\AutoDrive_config.xml') '<AutoDrive><MapName>Riverbend</MapName></AutoDrive>'
    Set-Content (Join-Path $games 'savegame10\AutoDrive_config.xml') '<AutoDrive><MapName>Flat_Acres_4X_map</MapName></AutoDrive>'
    New-Item -ItemType Directory $labNets | Out-Null
    Set-Content (Join-Path $labNets 'roundabout.xml') '<AutoDrive><MapName>lab</MapName></AutoDrive>'
    Set-Content (Join-Path $labNets 'bad name.xml') '<AutoDrive/>'
    Set-Content (Join-Path $labNets 'notes.txt') 'x'
    $list = @(Get-NetworkList $games $labNets)

    It 'lists every savegame with an AutoDrive config, by number, labelled with its map' {
        $sg = @($list | Where-Object { $_.source -eq 'savegame' })
        ($sg | ForEach-Object { $_.id }) -join ',' | Should Be 'savegame1,savegame10'
        $sg[0].label | Should Be 'savegame1 (Riverbend)'
        $sg[1].label | Should Be 'savegame10 (Flat_Acres_4X_map)'
        $sg[0].path | Should Be (Join-Path $games 'savegame1\AutoDrive_config.xml')
    }
    It 'lists the lab networks with plain names only' {
        $lab = @($list | Where-Object { $_.source -eq 'lab' })
        ($lab | ForEach-Object { $_.id }) -join ',' | Should Be 'lab-roundabout'
        $lab[0].label | Should Be 'drive-lab: roundabout'
    }
    It 'copes with folders that do not exist' {
        @(Get-NetworkList (Join-Path $TestDrive 'nope') (Join-Path $TestDrive 'nope2')).Count | Should Be 0
    }
    It 'gives the list as JSON without paths (always an array)' {
        $json = ConvertTo-NetworkListJson @($list[0])
        $json | Should Match '^\[\{'
        $json | Should Match '"id":"savegame1"'
        $json | Should Not Match 'path'
    }
}

Describe 'Resolve-NetworkFile' {
    $list = @([pscustomobject]@{ id = 'savegame3'; label = 'savegame3 (m)'; source = 'savegame'; path = 'C:\x\savegame3\AutoDrive_config.xml' },
              [pscustomobject]@{ id = 'lab-roundabout'; label = 'drive-lab: roundabout'; source = 'lab'; path = 'C:\lab\networks\roundabout.xml' })
    It 'gives the file of a listed id' {
        Resolve-NetworkFile $list 'savegame3' | Should Be 'C:\x\savegame3\AutoDrive_config.xml'
        Resolve-NetworkFile $list 'lab-roundabout' | Should Be 'C:\lab\networks\roundabout.xml'
    }
    It 'refuses anything not listed (no paths)' {
        Resolve-NetworkFile $list 'savegame4' | Should Be $null
        Resolve-NetworkFile $list '..\savegame3' | Should Be $null
        Resolve-NetworkFile $list 'savegame3/../../secret' | Should Be $null
        Resolve-NetworkFile $list 'C:\x\savegame3\AutoDrive_config.xml' | Should Be $null
        Resolve-NetworkFile $list '' | Should Be $null
    }
}

Describe 'Invoke-LabFile' {
    $lua = Find-LuaJit
    $dir = Join-Path $TestDrive 'lab dir'
    New-Item -ItemType Directory $dir | Out-Null
    Set-Content (Join-Path $dir 'echo.lua') 'local f = assert(io.open(arg[1], "rb")); io.write(''{"got":"'' .. f:read("*l") .. ''"}'')'
    $file = Join-Path $dir 'some input.xml'
    [System.IO.File]::WriteAllText($file, 'hello')
    It 'runs a lab script on a file (paths with spaces) and gives its output' {
        Invoke-LabFile $lua $dir 'echo.lua' $file | Should Be '{"got":"hello"}'
    }
    It 'gives an error as JSON when the script fails without output' {
        Set-Content (Join-Path $dir 'fail.lua') 'error("broken")'
        Invoke-LabFile $lua $dir 'fail.lua' $file | Should Match '^\{"error":".*broken'
    }
}

Describe 'network.lua through Invoke-LabFile' {
    $lua = Find-LuaJit
    $lab = Split-Path -Parent $here
    $script = Join-Path $lab 'network.lua'
    It 'reads an AutoDrive network' -Skip:(-not (Test-Path $script)) {
        $xml = Join-Path $TestDrive 'net.xml'
        Set-Content $xml ('<AutoDrive><MapName>t</MapName><waypoints><id>1,2</id><x>0,10</x><y>0,0</y><z>0,0</z>' +
                          '<out>2;-1</out><incoming>-1;1</incoming><flags>0,0</flags></waypoints></AutoDrive>')
        $out = Invoke-LabFile $lua $lab 'network.lua' $xml
        $out | Should Match '"nodes"'
        $out | Should Match '"edges"'
    }
}

Describe 'Get-NetworkRoute' {
    It 'maps /network/<id> to network.lua' {
        $r = Get-NetworkRoute '/network/savegame3'
        $r.script | Should Be 'network.lua'
        $r.id | Should Be 'savegame3'
    }
    It 'maps /check/<id> to check.lua (the network check, same ids)' {
        $r = Get-NetworkRoute '/check/lab-roundabout'
        $r.script | Should Be 'check.lua'
        $r.id | Should Be 'lab-roundabout'
    }
    It 'knows no other path' {
        Get-NetworkRoute '/networks' | Should Be $null
        Get-NetworkRoute '/check/' | Should Be $null
        Get-NetworkRoute '/checks/savegame3' | Should Be $null
    }
}

Describe 'check.lua through Invoke-LabFile' {
    $lua = Find-LuaJit
    $lab = Split-Path -Parent $here
    $script = Join-Path $lab 'check.lua'
    It 'checks an AutoDrive network' -Skip:(-not (Test-Path $script)) {
        $out = Invoke-LabFile $lua $lab 'check.lua' (Join-Path $lab 'tests\data\check_small.xml')
        $out | Should Match '"findings"'
        $out | Should Match '"summary"'
        $out | Should Match '"fix"'
        $out | Should Not Match '^{"error"'
    }
}

# ---------------------------------------------------------------------------------------------------------------
# the network editor: a snapshot of the network per editing session, edit.lua replaying the page's operations,
# saving into drive-lab/networks only

Describe 'Get-EditRoute' {
    It 'maps the editor routes (POST only)' {
        (Get-EditRoute 'POST' '/edit/start').action | Should Be 'start'
        (Get-EditRoute 'POST' '/edit').action | Should Be 'edit'
        (Get-EditRoute 'POST' '/edit/xml').action | Should Be 'xml'
        $r = Get-EditRoute 'POST' '/networks/my-net_2'
        $r.action | Should Be 'save'
        $r.name | Should Be 'my-net_2'
    }
    It 'knows nothing else' {
        Get-EditRoute 'GET' '/edit' | Should Be $null
        Get-EditRoute 'GET' '/networks/x' | Should Be $null
        Get-EditRoute 'POST' '/edit/other' | Should Be $null
        Get-EditRoute 'POST' '/networks' | Should Be $null
    }
}

Describe 'Test-EditToken' {
    It 'takes 16 hex digits only' {
        Test-EditToken 'a1b2c3d4e5f60718' | Should Be $true
        Test-EditToken '..\a1b2c3d4e5f6' | Should Be $false
        Test-EditToken 'A1B2C3D4E5F60718' | Should Be $false
        Test-EditToken '' | Should Be $false
        Test-EditToken $null | Should Be $false
    }
}

Describe 'New-EditSnapshot and Resolve-EditSnapshot' {
    $games = Join-Path $TestDrive 'games'
    New-Item -ItemType Directory (Join-Path $games 'savegame3') | Out-Null
    $orig = Join-Path $games 'savegame3\AutoDrive_config.xml'
    [System.IO.File]::WriteAllText($orig, '<AutoDrive><MapName>m</MapName></AutoDrive>')
    $list = @([pscustomobject]@{ id = 'savegame3'; label = 'savegame3 (m)'; source = 'savegame'; path = $orig })
    $editDir = Join-Path $TestDrive 'edits'
    It 'copies a listed network into the edit folder and gives its token' {
        $t = New-EditSnapshot $list 'savegame3' $editDir
        Test-EditToken $t | Should Be $true
        $file = Resolve-EditSnapshot $editDir $t
        $file | Should Be (Join-Path $editDir "$t.xml")
        [System.IO.File]::ReadAllText($file) | Should Be '<AutoDrive><MapName>m</MapName></AutoDrive>'
    }
    It 'the copy stays when the original changes (the game saving)' {
        $t = New-EditSnapshot $list 'savegame3' $editDir
        [System.IO.File]::WriteAllText($orig, '<AutoDrive>changed</AutoDrive>')
        [System.IO.File]::ReadAllText((Resolve-EditSnapshot $editDir $t)) | Should Match '<MapName>m</MapName>'
    }
    It 'refuses ids not listed and tokens that are no tokens or unknown' {
        New-EditSnapshot $list '..\secret' $editDir | Should Be $null
        Resolve-EditSnapshot $editDir '..\..\x' | Should Be $null
        Resolve-EditSnapshot $editDir '0000000000000000' | Should Be $null
    }
}

Describe 'Invoke-LabEdit (edit.lua)' {
    $lua = Find-LuaJit
    $lab = Split-Path -Parent $here
    $net = Join-Path $TestDrive 'net.xml'
    [System.IO.File]::WriteAllText($net, ('<AutoDrive><MapName>t</MapName><setting>1</setting><waypoints><id>1,2</id><x>0,0</x><y>0,0</y><z>0,30</z>' +
                                          '<out>2;-1</out><incoming>-1;1</incoming><flags>0,0</flags></waypoints></AutoDrive>'))
    It 'replays the operations and gives the network as JSON' {
        $out = Invoke-LabEdit $lua $lab $net '{"check":true,"ops":[{"op":"marker","id":2,"name":"Ziel"}]}'
        $out | Should Match '"nodes"'
        $out | Should Match '"name":"Ziel"'
        $out | Should Match '"findings"'
    }
    It 'writes the edited network to a file when asked' {
        $file = Join-Path $TestDrive 'out.xml'
        $out = Invoke-LabEdit $lua $lab $net '{"ops":[{"op":"delete","nodes":[1]}]}' $file
        $out | Should Match '"saved":true'
        [System.IO.File]::ReadAllText($file) | Should Match '<setting>1</setting>'
        [System.IO.File]::ReadAllText($file) | Should Match '<id>1</id>'
    }
}

Describe 'Save-EditedNetwork' {
    $lua = Find-LuaJit
    $lab = Split-Path -Parent $here
    $net = Join-Path $TestDrive 'base.xml'
    [System.IO.File]::WriteAllText($net, ('<AutoDrive><MapName>t</MapName><waypoints><id>1,2</id><x>0,0</x><y>0,0</y><z>0,30</z>' +
                                          '<out>2;-1</out><incoming>-1;1</incoming><flags>0,0</flags></waypoints></AutoDrive>'))
    $labNets = Join-Path $TestDrive 'networks'
    New-Item -ItemType Directory $labNets | Out-Null
    It 'writes drive-lab/networks/<name>.xml' {
        $r = Save-EditedNetwork $lua $lab $net '{"ops":[]}' $labNets 'mein-netz' $false
        $r.status | Should Be 200
        Test-Path (Join-Path $labNets 'mein-netz.xml') | Should Be $true
        [System.IO.File]::ReadAllText((Join-Path $labNets 'mein-netz.xml')) | Should Match '<waypoints>'
    }
    It 'does not overwrite unless asked' {
        (Save-EditedNetwork $lua $lab $net '{"ops":[]}' $labNets 'mein-netz' $false).status | Should Be 409
        (Save-EditedNetwork $lua $lab $net '{"ops":[]}' $labNets 'mein-netz' $true).status | Should Be 200
    }
    It 'refuses names that are paths' {
        (Save-EditedNetwork $lua $lab $net '{"ops":[]}' $labNets '..\savegame3\AutoDrive_config' $true).status | Should Be 400
        (Save-EditedNetwork $lua $lab $net '{"ops":[]}' $labNets 'a/b' $true).status | Should Be 400
        Test-Path (Join-Path $TestDrive 'savegame3') | Should Be $false
    }
    It 'writes nothing when the edit fails' {
        $r = Save-EditedNetwork $lua $lab (Join-Path $TestDrive 'missing.xml') '{"ops":[]}' $labNets 'kaputt' $false
        $r.status | Should Be 500
        Test-Path (Join-Path $labNets 'kaputt.xml') | Should Be $false
    }
}
