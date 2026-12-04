# Packs probe\FS25_PerfProbe into dist\FS25_PerfProbe.zip.
#   .\tools\build.ps1            build only
#   .\tools\build.ps1 -Install   build and copy the zip into the FS25 mods folder
param([switch]$Install)
$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent $PSScriptRoot
$src = Join-Path $root 'probe\FS25_PerfProbe'
$dist = Join-Path $root 'dist'
$icon = Join-Path $src 'icon_PerfProbe.dds'
if (-not (Test-Path $icon)) { & (Join-Path $PSScriptRoot 'make-icon.ps1') -Path $icon }

New-Item -ItemType Directory -Force $dist | Out-Null
$zip = Join-Path $dist 'FS25_PerfProbe.zip'
if (Test-Path $zip) { Remove-Item $zip -Force }

Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
$archive = [System.IO.Compression.ZipFile]::Open($zip, [System.IO.Compression.ZipArchiveMode]::Create)
try {
    Get-ChildItem $src -File -Recurse | ForEach-Object {
        # forward slashes: FS expects zip entries like a normal zip tool writes them
        $rel = $_.FullName.Substring($src.Length + 1).Replace('\', '/')
        [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $_.FullName, $rel) | Out-Null
    }
} finally {
    $archive.Dispose()
}
"Built: $zip"

if ($Install) {
    $docs = [Environment]::GetFolderPath('MyDocuments')
    $mods = Join-Path $docs 'My Games\FarmingSimulator2025\mods'
    if (-not (Test-Path $mods)) { $mods = Join-Path $env:USERPROFILE 'Documents\My Games\FarmingSimulator2025\mods' }
    if (-not (Test-Path $mods)) { throw "FS25 mods folder not found: $mods" }
    Copy-Item $zip $mods -Force
    "Installed: $(Join-Path $mods 'FS25_PerfProbe.zip')"
}
