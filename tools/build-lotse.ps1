# Builds FS25_Lotse: game/FS25_Lotse and the modules of drive-lab/lua (game/build.lua) -> build/FS25_Lotse -> checked
# with the game's own scripts -> dist/FS25_Lotse.zip. Installs nothing.
#   powershell -ExecutionPolicy Bypass -File .\tools\build-lotse.ps1
# The game's scripts (sdk/debugger/gameSource.zip of the installed game) are unpacked into build/gamesource, and the
# user's Claas Cargos 750 from his mods folder into build/vehicles: both only for the checks, neither is part of the
# mod or of this repository. A newer game is unpacked again, so the mod is checked against it.
# -OutDir: where the zip goes. -NoCheck: only build (used by the tests).
# The version is the git tag lotse-v<number> of the commit it builds (drive-lab/features/versions.feature): without one, or
# with what the mod is built from changed since, it stops. -Untagged: build anyway, as 0.0.0.0, never to be installed.
[CmdletBinding()]
param([string]$OutDir, [switch]$NoCheck, [switch]$Untagged)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$modName = 'FS25_Lotse'
$build = Join-Path $root 'build'
$stage = Join-Path $build $modName
if (-not $OutDir) { $OutDir = Join-Path $root 'dist' }
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem

$lua = @((Get-Command luajit -ErrorAction SilentlyContinue).Source,
         "$env:LOCALAPPDATA\Programs\LuaJIT\bin\luajit.exe") | Where-Object { $_ -and (Test-Path $_) } | Select-Object -First 1
if (-not $lua) { throw 'luajit not found. Install with: winget install DEVCOM.LuaJIT' }

"== $modName"
if (Test-Path $stage) { Remove-Item $stage -Recurse -Force }
New-Item -ItemType Directory -Force $stage, $OutDir | Out-Null
$buildArgs = @((Join-Path $root 'game\build.lua'), ($root -replace '\\', '/'), ($stage -replace '\\', '/'))
if ($Untagged) { $buildArgs += '--untagged' }
& $lua @buildArgs
if ($LASTEXITCODE -ne 0) { throw 'game/build.lua failed, see above' }
& (Join-Path $PSScriptRoot 'make-icon.ps1') -Path (Join-Path $stage 'icon_Lotse.dds') | Out-Null

if (-not $NoCheck) {
    "== The game's scripts"
    $game = if ($env:LOTSE_GAME) { $env:LOTSE_GAME } else { Join-Path ${env:ProgramFiles(x86)} 'Steam\steamapps\common\Farming Simulator 25' }
    $zip = Join-Path $game 'sdk\debugger\gameSource.zip'
    if (-not (Test-Path $zip)) { throw "the game's scripts are not at $zip (other folder: set LOTSE_GAME)" }
    $source = Join-Path $build 'gamesource'
    $stamp = Join-Path $source 'stamp.txt'
    $ticks = (Get-Item $zip).LastWriteTimeUtc.Ticks.ToString()
    if (-not (Test-Path $stamp) -or (Get-Content $stamp -Raw).Trim() -ne $ticks) {
        if (Test-Path $source) { Remove-Item $source -Recurse -Force }
        [IO.Compression.ZipFile]::ExtractToDirectory($zip, $source)
        Set-Content -Path $stamp -Value $ticks
    }
    "  $((Get-ChildItem (Join-Path $source 'dataS') -Recurse -Filter *.lua).Count) scripts"
    $pack = Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'My Games\FarmingSimulator2025\mods\FS25_claasFlieglTrailerPack.zip'
    $vehicles = Join-Path $build 'vehicles'
    if (Test-Path $pack) {
        New-Item -ItemType Directory -Force $vehicles | Out-Null
        $archive = [IO.Compression.ZipFile]::OpenRead($pack)
        try {
            foreach ($entry in $archive.Entries | Where-Object { $_.FullName -match '(^|/)cargos750\.(xml|i3d)$' }) {
                [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, (Join-Path $vehicles $entry.Name), $true)
            }
        } finally { $archive.Dispose() }
    } else { "  NOTE: no Claas Cargos 750 in the mods folder: the checks that drive with it are skipped" }

    "== The mod as built, with the game's scripts"
    $env:TEST_ONLY = 'test_game_'
    $env:PESTER = '0'
    $env:LOTSE_MOD = $stage -replace '\\', '/'
    try {
        & $lua (Join-Path $root 'drive-lab\tests\run.lua')
        if ($LASTEXITCODE -ne 0) { throw 'the mod as built fails its checks, see above' }
    } finally { Remove-Item Env:TEST_ONLY, Env:PESTER, Env:LOTSE_MOD }
}

$out = Join-Path $OutDir "$modName.zip"
if (Test-Path $out) { Remove-Item $out -Force }
$archive = [IO.Compression.ZipFile]::Open($out, [IO.Compression.ZipArchiveMode]::Create)
try {
    Get-ChildItem $stage -File -Recurse | ForEach-Object {
        # forward slashes: the game expects zip entries as a normal zip tool writes them
        $rel = $_.FullName.Substring($stage.Length + 1).Replace('\', '/')
        [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $_.FullName, $rel) | Out-Null
    }
} finally { $archive.Dispose() }
"Built: $out"
