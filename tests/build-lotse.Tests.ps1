# tools/build-lotse.ps1: the zip the game gets. (The mod itself: drive-lab/tests/test_game_*.lua)
$root = Split-Path -Parent $PSScriptRoot
Add-Type -AssemblyName System.IO.Compression.FileSystem

Describe 'build-lotse.ps1' {
    $out = Join-Path $TestDrive 'out'
    # (-Untagged: what is in the zip, whatever commit this is; the version from the tag is drive-lab's test_game_version)
    & (Join-Path $root 'tools\build-lotse.ps1') -OutDir $out -NoCheck -Untagged | Out-Null
    $archive = [IO.Compression.ZipFile]::OpenRead((Join-Path $out 'FS25_Lotse.zip'))
    $names = @($archive.Entries | ForEach-Object { $_.FullName })
    $reader = New-Object IO.StreamReader(($archive.Entries | Where-Object { $_.FullName -eq 'modDesc.xml' }).Open())
    [xml]$desc = $reader.ReadToEnd()
    $reader.Dispose()
    $archive.Dispose()

    It 'has modDesc.xml at the top and everything it names' {
        $names -contains 'modDesc.xml' | Should Be $true
        foreach ($file in @($desc.modDesc.extraSourceFiles.sourceFile | ForEach-Object { $_.filename }) + $desc.modDesc.iconFilename) {
            $names -contains $file | Should Be $true
        }
    }
    It 'has the modules of drive-lab/lua, and nothing of the game or of a vehicle' {
        $names -contains 'modules/drive_Driver.lua' | Should Be $true
        $names -contains 'modules/plan_Planner.lua' | Should Be $true
        @($names | Where-Object { $_ -notmatch '^(modDesc\.xml|icon_Lotse\.dds|scripts/\w+\.lua|modules/\w+\.lua|gui/\w+\.xml)$' }).Count | Should Be 0
    }
}
