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
